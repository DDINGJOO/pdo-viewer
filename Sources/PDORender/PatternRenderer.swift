import CoreGraphics
import CoreText
import Foundation
import PDOKit
import simd

public let pointsPerMillimetre = 72 / 25.4

/// A numbered, coloured marker on a glued edge.
public struct EdgeMark: Sendable {
    /// The part whose edge it is.
    public var part: Int
    public var a, b: SIMD2<Double>
    /// Unit vector pointing away from the part.
    public var outward: SIMD2<Double>
    public var label: String
    public var color: RGBA
    public init(part: Int, a: SIMD2<Double>, b: SIMD2<Double>, outward: SIMD2<Double> = .zero, label: String, color: RGBA) {
        (self.part, self.a, self.b, self.outward, self.label, self.color) = (part, a, b, outward, label, color)
    }
}

/// Draws the pattern into any Core Graphics context, so screen, PDF and printer look the same.
public final class PatternRenderer: Sendable {
    public struct Options {
        /// Line width in millimetres.
        public var lineWidth = 0.12
        /// Parts drawn at full strength. `nil` draws everything normally.
        public var emphasized: Set<Int>?
        /// Draws just these parts, without texts and pictures. `nil` draws everything.
        public var only: Set<Int>?
        public var selected: Int?
        public var marks: [EdgeMark] = []
        /// Upper limit; marks on short edges are smaller so that neighbours do not overlap.
        public var markFontSize = 3.0
        /// Enlarges the dashes of fold lines, for drawings that are not life size.
        public var dashScale = 1.0
        /// Puts the numbers beside the edge instead of on it, for parts narrower than a number.
        public var marksOutside = false
        /// Turns the numbers, so they stay upright when the context is rotated.
        public var markTurn = 0.0
        public init() {}
    }

    public let document: PDODocument
    public let geometry: PatternGeometry
    /// Pictures of the textured materials, by material.
    public let images: [Int: CGImage]

    public init(document: PDODocument, geometry: PatternGeometry) {
        (self.document, self.geometry) = (document, geometry)
        images = Dictionary(uniqueKeysWithValues: document.materials.enumerated().compactMap { i, m in
            m.texture.flatMap(Self.image).map { (i, $0) }
        })
    }

    public static func image(_ t: Texture) -> CGImage? {
        guard let provider = CGDataProvider(data: t.rgb as CFData) else { return nil }
        return CGImage(
            width: t.width, height: t.height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: t.width * 3,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: [], provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Draws everything touching `area`. The context must use pattern millimetres with y pointing down.
    public func draw(in ctx: CGContext, area: MMRect, options: Options = Options()) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if options.only == nil { for image in document.unfolding?.imagesBelow ?? [] { draw(image, in: ctx) } }
        for (i, part) in geometry.parts.enumerated() where part.bounds.touches(area) && options.only?.contains(i) ?? true {
            ctx.saveGState()
            if let e = options.emphasized, !e.contains(i) { ctx.setAlpha(0.22) }
            draw(part, selected: options.selected == i, options, in: ctx)
            ctx.restoreGState()
        }
        if options.only == nil {
            for image in document.unfolding?.imagesAbove ?? [] { draw(image, in: ctx) }
            for text in document.unfolding?.texts ?? [] { draw(text, in: ctx) }
        }
        for mark in options.marks { draw(mark, options, in: ctx) }
    }

    private func draw(_ part: PatternGeometry.PartShape, selected: Bool, _ options: Options, in ctx: CGContext) {
        for face in part.faces {
            if let m = face.material, let image = images[m] {
                draw(face, image, in: ctx)
            } else {
                let c = face.material.map { document.materials[$0].color2D } ?? RGBA(r: 1, g: 1, b: 1, a: 1)
                ctx.addPath(path(face.points))
                ctx.setFillColor(c.cgColor)
                ctx.fillPath()
            }
        }
        if selected {
            for face in part.faces { ctx.addPath(path(face.points)) }
            ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.55, blue: 1, alpha: 0.22))
            ctx.fillPath()
        }
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        ctx.setLineWidth(options.lineWidth)
        if document.settings.cutStyle != .none {
            for f in part.flaps { ctx.addLines(between: f.map(\.cgPoint)) }
            stroke(part.segments.filter { $0.kind == .cut && !$0.isHidden }, [], options, in: ctx)
        }
        // Folds always differ on paper even if the author used the same style for both.
        let settings = document.settings
        if settings.mountainStyle != .none {
            stroke(part.segments.filter { $0.kind == .mountain && !$0.isHidden }, Self.mountainDash, options, in: ctx)
        }
        if settings.valleyStyle != .none {
            stroke(part.segments.filter { $0.kind == .valley && !$0.isHidden }, Self.valleyDash, options, in: ctx)
        }
    }

    /// Dash patterns in millimetres.
    public static let mountainDash = [1.6, 0.9], valleyDash = [2.6, 0.8, 0.4, 0.8]

    private func stroke(_ segments: [PatternGeometry.Segment], _ dash: [Double], _ options: Options, in ctx: CGContext) {
        for s in segments { ctx.move(to: s.a.cgPoint); ctx.addLine(to: s.b.cgPoint) }
        ctx.setLineDash(phase: 0, lengths: dash.map { $0 * options.dashScale })
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }

    private func draw(_ face: PatternGeometry.FaceShape, _ image: CGImage, in ctx: CGContext) {
        let triangles = triangulate(face.points)
        if let (map, origin) = Self.wholeFaceMapping(face, triangles) {
            fill(face.points, face.uvs, image, map, origin, in: ctx)
            return
        }
        for (i, j, k) in triangles {
            let u = [face.uvs[i], face.uvs[j], face.uvs[k]], p = [face.points[i], face.points[j], face.points[k]]
            let map = Self.mapping(u, p)
            fill(p, u, image, map?.0, map?.1 ?? .zero, in: ctx)
        }
    }

    /// Transform from texture space (0...1, v down) to the page, `nil` for collapsed texture coordinates.
    private static func mapping(_ u: [SIMD2<Double>], _ p: [SIMD2<Double>]) -> (simd_double2x2, SIMD2<Double>)? {
        let m = simd_double2x2(u[1] - u[0], u[2] - u[0])
        guard abs(m.determinant) > 1e-12 else { return nil }
        let t = simd_double2x2(p[1] - p[0], p[2] - p[0]) * m.inverse
        return (t, p[0] - t * u[0])
    }

    /// One transform for the full face if the texture is not distorted, which avoids seams between triangles.
    private static func wholeFaceMapping(
        _ face: PatternGeometry.FaceShape, _ triangles: [(Int, Int, Int)]
    ) -> (simd_double2x2, SIMD2<Double>)? {
        for (i, j, k) in triangles {
            guard let (t, o) = mapping([face.uvs[i], face.uvs[j], face.uvs[k]],
                                       [face.points[i], face.points[j], face.points[k]]) else { continue }
            let fits = zip(face.uvs, face.points).allSatisfy { simd_distance(t * $0 + o, $1) < 0.05 }
            return fits ? (t, o) : nil
        }
        return nil
    }

    private func fill(
        _ p: [SIMD2<Double>], _ u: [SIMD2<Double>], _ image: CGImage,
        _ map: simd_double2x2?, _ o: SIMD2<Double>, in ctx: CGContext
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setShouldAntialias(false)
        ctx.addPath(path(p))
        guard let t = map else {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillPath(); return
        }
        ctx.clip()
        ctx.concatenate(CGAffineTransform(a: t.columns.0.x, b: t.columns.0.y, c: t.columns.1.x,
                                          d: t.columns.1.y, tx: o.x, ty: o.y))
        // Textures repeat, so cover every tile the triangle touches.
        let low = u.reduce(u[0], simd_min).rounded(.down), high = u.reduce(u[0], simd_max).rounded(.down)
        guard simd_reduce_max(abs(low)) < 1e6, simd_reduce_max(high - low) < 64 else {
            // Too many repeats to draw one by one. A single stretched copy at least keeps the colours.
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: low.x, y: low.y, width: high.x - low.x + 1, height: high.y - low.y + 1))
            return
        }
        for x in Int(low.x)...Int(high.x) {
            for y in Int(low.y)...Int(high.y) {
                drawUpright(image, CGRect(x: x, y: y, width: 1, height: 1), in: ctx)
            }
        }
    }

    private func draw(_ image: PlacedImage, in ctx: CGContext) {
        guard let picture = Self.image(image.texture) else { return }
        drawUpright(picture, image.bounds.cgRect, in: ctx)
    }

    /// Core Graphics draws images y-up; this context is y-down.
    private func drawUpright(_ image: CGImage, _ rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private func draw(_ block: TextBlock, in ctx: CGContext) {
        let size = max(1, Double(block.fontSize)) / pointsPerMillimetre
        let font = CTFontCreateWithName((block.fontName.isEmpty ? "Helvetica" : block.fontName) as CFString, size, nil)
        var y = block.bounds.y + CTFontGetAscent(font)
        for text in block.lines {
            draw(text, font, block.color.cgColor, at: CGPoint(x: block.bounds.x, y: y), in: ctx)
            y += CTFontGetAscent(font) + CTFontGetDescent(font) + max(0, block.lineSpacing.isFinite ? block.lineSpacing : 0)
        }
    }

    private func draw(_ text: String, _ font: CTFont, _ color: CGColor, at p: CGPoint, in ctx: CGContext) {
        let line = Self.line(text, font, color)
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func line(_ text: String, _ font: CTFont, _ color: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
    }

    private func draw(_ mark: EdgeMark, _ options: Options, in ctx: CGContext) {
        let size = min(options.markFontSize, simd_distance(mark.a, mark.b) * 0.6)
        guard size > 0 else { return }
        ctx.setStrokeColor(mark.color.cgColor)
        ctx.setLineWidth(size * 0.28)
        ctx.move(to: mark.a.cgPoint)
        ctx.addLine(to: mark.b.cgPoint)
        ctx.strokePath()
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let line = Self.line(mark.label, font, CGColor(gray: 1, alpha: 1))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        let h = size * 1.25, centre = (mark.a + mark.b) / 2 + (options.marksOutside ? mark.outward * h * 0.55 : .zero)
        let w = max(h, width + size * 0.4)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.rotate(by: options.markTurn)
        let badge = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        ctx.addPath(CGPath(roundedRect: badge, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
        ctx.setFillColor(mark.color.cgColor)
        ctx.fillPath()
        draw(mark.label, font, CGColor(gray: 1, alpha: 1),
             at: CGPoint(x: -width / 2, y: size * 0.36), in: ctx)
    }

    private func path(_ points: [SIMD2<Double>]) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: points.map(\.cgPoint))
        p.closeSubpath()
        return p
    }
}

public extension SIMD2<Double> { var cgPoint: CGPoint { CGPoint(x: x, y: y) } }
public extension MMRect {
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    func touches(_ o: MMRect) -> Bool { x <= o.maxX && o.x <= maxX && y <= o.maxY && o.y <= maxY }
}
public extension RGBA {
    var cgColor: CGColor {
        func c(_ v: Float) -> CGFloat { v.isFinite ? CGFloat(min(1, max(0, v))) : 1 }
        return CGColor(srgbRed: c(r), green: c(g), blue: c(b), alpha: c(a))
    }
}
