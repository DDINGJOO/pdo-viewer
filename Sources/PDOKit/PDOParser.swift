import Foundation
import simd

/// Reads "version 3" PDO files: sub-versions 4 (Designer 2), 5 (Designer 3) and 6 (Designer 4 and later).
public enum PDOParser {
    static let magic = Array("version 3\n".utf8)
    /// Closes the settings block. Newer writers use the second value and append a view transform,
    /// most of them after one extra flag byte.
    static let endMarker = 9999, endMarkerWithTransform = 9998

    public static func parse(_ data: Data) throws -> PDODocument {
        var reader = BinaryReader(data)
        guard data.count >= magic.count, Array(try reader.take(magic.count)) == magic else { throw PDOError.notPDO }
        var warnings: [PDOWarning] = []

        let version = try reader.i32()
        guard (4...6).contains(version) else { throw PDOError.unsupportedVersion(version) }
        reader.wideStrings = try reader.i32() != 0
        let build = try reader.i32()
        var application = ""
        if version >= 5 {
            application = try reader.string(shifted: false)
            reader.stringShift = UInt8(truncatingIfNeeded: try reader.i32())
        }
        let locale = try reader.string()
        let codePage = try reader.string()
        reader.narrowEncodings = narrowEncodings(locale: locale, codePage: codePage)
        let lock = try reader.i32()
        try skipProtectionBlock(&reader, version: version)
        _ = try reader.f64s(4) // overall size and origin; derived from the vertices instead

        var objects = try reader.list(minimumItemSize: 17, of: "object", object)
        var materials: [Material] = []
        var budget = pictureBudget
        for _ in 0..<(try reader.count(minimumItemSize: 85, of: "material")) {
            materials.append(try material(&reader, &budget, &warnings))
        }

        var unfolding: Unfolding?
        if try reader.bool() { unfolding = try unfold(&reader, version: version, &budget, &warnings) }
        else { warnings.append(.noUnfolding) }

        let settings = readSettings(&reader, version: version, &warnings)
        validate(&objects, &unfolding, materialCount: materials.count, &warnings)
        if reader.guessedText { warnings.append(.guessedTextEncoding) }
        return PDODocument(
            version: version, build: build, application: application, isEditLocked: lock != 0,
            objects: objects, materials: materials, unfolding: unfolding,
            settings: settings, warnings: warnings)
    }

    // MARK: Header

    /// Windows code pages by language. English is missing on purpose: it says nothing about the names
    /// in the file, and patterns with Japanese names marked as English exist.
    private static let codePages: [(page: UInt32, languages: Set<String>)] = [
        (932, ["ja"]), (949, ["ko"]), (936, ["zh"]), (874, ["th"]), (1258, ["vi"]),
        (1250, ["pl", "cs", "sk", "hu", "ro", "hr", "sl", "sq"]), (1251, ["ru", "uk", "be", "bg", "mk", "sr"]),
        (1252, ["de", "fr", "es", "it", "pt", "nl", "sv", "da", "nb", "nn", "no", "fi", "is", "ca", "eu", "gl", "id", "ms"]),
        (1253, ["el"]), (1254, ["tr", "az"]), (1255, ["he"]), (1256, ["ar", "fa", "ur"]), (1257, ["lt", "lv", "et"]),
    ]

    private static func narrowEncodings(locale: String, codePage: String) -> [String.Encoding] {
        if let page = UInt32(codePage), page > 0 { return [BinaryReader.encoding(windowsCodePage: page)] }
        let tags = locale.lowercased().split { "-_".contains($0) }.map(String.init)
        let language = tags.first ?? ""
        if language == "zh", !Set(tags).isDisjoint(with: ["tw", "hk", "mo", "hant"]) {
            return [BinaryReader.encoding(windowsCodePage: 950)]
        }
        if let known = codePages.first(where: { $0.languages.contains(language) }) {
            return [BinaryReader.encoding(windowsCodePage: known.page)]
        }
        return [932, 1252].map(BinaryReader.encoding(windowsCodePage:))
    }

    /// The block holds a 32-character digest plus flags. Later writers put two flag bytes in front of
    /// the digest and padding doubles after it; earlier ones put the two flag bytes behind it.
    /// The digest's fixed length tells the two layouts apart.
    private static func skipProtectionBlock(_ reader: inout BinaryReader, version: Int) throws {
        guard version >= 5 else { _ = try reader.string(); return }
        let digestLength = reader.wideStrings ? 66 : 33
        if version == 5, reader.peekI32() == digestLength {
            _ = try reader.string()
            _ = try reader.take(2)
        } else {
            _ = try reader.take(2)
            _ = try reader.string()
            let start = reader.offset
            let doubles = abs(try reader.i32())
            guard doubles <= reader.remaining / 8 else {
                throw PDOError.corrupt(offset: start, reason: "impossible header padding \(doubles)")
            }
            _ = try reader.take(doubles * 8)
        }
    }

    // MARK: 3D model

    private static func object(_ r: inout BinaryReader) throws -> Object3D {
        let name = try r.string()
        let visible = try r.bool()
        let vertices = try r.list(minimumItemSize: 24, of: "vertex") {
            SIMD3(try $0.f64(), try $0.f64(), try $0.f64())
        }
        let faces = try r.list(minimumItemSize: 44, of: "face", face)
        let edges = try r.list(minimumItemSize: 22, of: "edge") { r in
            let a = try r.i32(), b = try r.i32(), v1 = try r.i32(), v2 = try r.i32()
            _ = try r.take(6)
            return Edge(faceA: a, faceB: b < 0 ? nil : b, vertexA: v1, vertexB: v2)
        }
        return Object3D(name: name, isVisible: visible, vertices: vertices, faces: faces, edges: edges)
    }

    private static func face(_ r: inout BinaryReader) throws -> Face {
        let material = try r.i32(), part = try r.i32()
        _ = try r.take(32) // flattening rotation; the 2D coordinates already include it
        let corners = try r.list(minimumItemSize: 85, of: "face corner") { r in
            let vertex = try r.i32()
            let v = try r.f64s(4)
            let flap = try r.bool()
            let f = try r.f64s(3)
            _ = try r.take(24) // per-line colours
            return Corner(
                vertex: vertex, position: SIMD2(v[0], v[1]), uv: SIMD2(v[2], v[3]),
                hasFlap: flap, flapHeight: f[0], flapAngleStart: f[1], flapAngleEnd: f[2])
        }
        return Face(material: material < 0 ? nil : material, part: part < 0 ? nil : part, corners: corners)
    }

    // MARK: Materials

    /// Bytes all unpacked pictures of a file may take together. A small file could otherwise ask for
    /// many gigabytes.
    static let pictureBudget = 512 << 20

    private static func material(
        _ r: inout BinaryReader, _ budget: inout Int, _ warnings: inout [PDOWarning]
    ) throws -> Material {
        let name = try r.string()
        let c = try (0..<20).map { _ in try r.f32() }
        var result = Material(
            name: name,
            color3D: RGBA(r: c[4], g: c[5], b: c[6], a: c[7]),
            color2D: RGBA(r: c[17], g: c[18], b: c[19], a: c[16]), // stored as ARGB
            texture: nil)
        if try r.bool() {
            result.texture = try texture(&r, &budget)
            if result.texture == nil { warnings.append(.unreadableTexture(material: name)) }
        }
        return result
    }

    /// Returns `nil` when the picture itself is damaged or too large; the reader is then already past it.
    static func texture(_ r: inout BinaryReader, _ budget: inout Int) throws -> Texture? {
        let width = try r.i32(), height = try r.i32()
        let data = try r.take(try r.count(minimumItemSize: 1, of: "texture byte"))
        guard (1...32768).contains(width), (1...32768).contains(height),
              // Deflate cannot expand more than about 1032 times.
              width * height * 3 <= data.count * 1040, width * height * 3 <= budget,
              let rgb = inflateZlib(data, expectedSize: width * height * 3) else { return nil }
        budget -= rgb.count
        return Texture(width: width, height: height, rgb: rgb)
    }

    // MARK: Pattern

    private static func rect(_ r: inout BinaryReader) throws -> MMRect {
        let v = try r.f64s(4)
        return MMRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    private static func unfold(
        _ r: inout BinaryReader, version: Int, _ budget: inout Int, _ warnings: inout [PDOWarning]
    ) throws -> Unfolding {
        let scale = try r.f64()
        _ = try r.u8()
        let bounds = try rect(&r)
        let parts = try r.list(minimumItemSize: 40, of: "part") { r in
            Part(object: try r.i32(), bounds: try rect(&r), name: version >= 5 ? try r.string() : "",
                 lines: try r.list(minimumItemSize: 15, of: "pattern line", line))
        }
        let texts = try r.list(minimumItemSize: 56, of: "text block") { r in
            let bounds = try rect(&r), spacing = try r.f64()
            let c = try r.take(4).map { Float($0) / 255 }
            return TextBlock(
                bounds: bounds, lineSpacing: spacing, color: RGBA(r: c[0], g: c[1], b: c[2], a: 1),
                fontSize: try r.i32(), fontName: try r.string(),
                lines: try r.list(minimumItemSize: 4, of: "text line") { try $0.string() })
        }
        var unreadable = 0
        func images(_ r: inout BinaryReader) throws -> [PlacedImage] {
            try r.list(minimumItemSize: 44, of: "image") { r -> PlacedImage? in
                let bounds = try rect(&r)
                guard let picture = try texture(&r, &budget) else { unreadable += 1; return nil }
                return PlacedImage(bounds: bounds, texture: picture)
            }.compactMap { $0 }
        }
        let above = try images(&r), below = try images(&r)
        if unreadable > 0 { warnings.append(.unreadableImages(unreadable)) }
        return Unfolding(scale: scale, bounds: bounds, parts: parts, texts: texts,
                         imagesAbove: above, imagesBelow: below)
    }

    private static func line(_ r: inout BinaryReader) throws -> PatternLine {
        let hidden = try r.bool(), type = try r.i32()
        _ = try r.u8()
        let first = PatternLine.End(face: try r.i32(), vertex: try r.i32())
        let second = try r.bool() ? PatternLine.End(face: try r.i32(), vertex: try r.i32()) : nil
        return PatternLine(isHidden: hidden, type: type, first: first, second: second)
    }

    // MARK: Settings

    /// Settings only affect presentation, so failing to read them is a warning, not an error.
    /// The fixed end marker proves which of the two known layouts the file uses.
    private static func readSettings(
        _ reader: inout BinaryReader, version: Int, _ warnings: inout [PDOWarning]
    ) -> PageSettings {
        for hasExtraItems in [version == 6, version != 6] {
            var attempt = reader
            if let (settings, paper, styles) = try? settingsBlock(&attempt, version: version, extraItems: hasExtraItems) {
                reader = attempt
                if let paper { warnings.append(.unknownPaperType(paper)) }
                if styles > 0 { warnings.append(.unknownLineStyles(styles)) }
                return settings
            }
        }
        warnings.append(.unreadableSettings)
        return PageSettings()
    }

    private static let paperSizes: [Int: (Double, Double)] = [
        0: (210, 297), 1: (297, 420), 2: (420, 594), 3: (594, 841),
        4: (182, 257), 5: (257, 364), 6: (364, 515), 7: (515, 728), 8: (728, 1030),
        9: (215.9, 279.4), 10: (215.9, 355.6),
    ]

    private static func settingsBlock(
        _ r: inout BinaryReader, version: Int, extraItems: Bool
    ) throws -> (PageSettings, unknownPaper: Int?, unknownStyles: Int) {
        if extraItems {
            _ = try r.list(minimumItemSize: 4, of: "extra item") { r in
                _ = try r.take(4 * (try r.count(minimumItemSize: 4, of: "extra value")))
            }
        }
        var s = PageSettings()
        s.showFlaps = try r.bool()
        _ = try r.take(3) // edge ID display and face material switches
        s.hideFlatFolds = try r.bool()
        s.flatFoldAngle = Double(try r.i32())
        _ = try r.u8()
        let styles = try (0..<3).map { _ in LineStyle(rawValue: try r.i32()) }
        (s.mountainStyle, s.valleyStyle, s.cutStyle) = (styles[0] ?? .solid, styles[1] ?? .solid, styles[2] ?? .solid)
        _ = try r.i32() // edge ID font size
        let paper = try r.i32()
        var unknownPaper: Int?
        if paper == 11 {
            let w = try r.f64(), h = try r.f64()
            guard w.isFinite, h.isFinite, (10...10000).contains(w), (10...10000).contains(h) else {
                throw PDOError.corrupt(offset: r.offset, reason: "impossible paper size")
            }
            (s.paperWidth, s.paperHeight) = (w, h)
        } else if let size = paperSizes[paper] {
            (s.paperWidth, s.paperHeight) = size
        } else {
            unknownPaper = paper
        }
        if try r.i32() == 1 { swap(&s.paperWidth, &s.paperHeight) }
        s.marginSide = Double(try r.i32())
        s.marginTop = Double(try r.i32())
        guard s.marginSide >= 0, s.marginTop >= 0,
              s.marginSide * 2 < s.paperWidth, s.marginTop * 2 < s.paperHeight else {
            throw PDOError.corrupt(offset: r.offset, reason: "impossible margins")
        }
        _ = try r.take(12 * 8 + 1 + 8) // dash patterns, outline padding, scale factor
        if version >= 5 {
            s.author = try r.string()
            s.comment = try r.string()
        }
        let marker = r.peekI32()
        if marker != endMarker && marker != endMarkerWithTransform {
            _ = try r.u8()
            guard r.peekI32() == endMarkerWithTransform else {
                throw PDOError.corrupt(offset: r.offset, reason: "end marker missing")
            }
        }
        return (s, unknownPaper, styles.count { $0 == nil })
    }

    // MARK: Validation

    /// Drops references that point outside the file's own tables so later code can index freely.
    private static func validate(
        _ objects: inout [Object3D], _ unfolding: inout Unfolding?, materialCount: Int,
        _ warnings: inout [PDOWarning]
    ) {
        var badFaces = 0, badEdges = 0, badLines = 0, unknownTypes = 0
        let parts = unfolding?.parts ?? []
        for o in objects.indices {
            let vertices = objects[o].vertices
            for f in objects[o].faces.indices {
                let face = objects[o].faces[f]
                let usable = face.corners.count >= 3 && face.corners.allSatisfy {
                    vertices.indices.contains($0.vertex) && vertices[$0.vertex].isFinite
                        && $0.position.isFinite && $0.uv.isFinite
                }
                if !usable { objects[o].faces[f].corners = [] }
                let badMaterial = face.material.map { $0 >= materialCount } ?? false
                let badPart = face.part.map { !parts.indices.contains($0) || parts[$0].object != o } ?? false
                if badMaterial { objects[o].faces[f].material = nil }
                if badPart { objects[o].faces[f].part = nil }
                // Without a pattern every part reference dangles; that is already reported.
                if !usable || badMaterial || (badPart && unfolding != nil) { badFaces += 1 }
            }
            let faces = objects[o].faces
            let before = objects[o].edges.count
            objects[o].edges.removeAll { e in
                !hasCorner(faces, e.faceA, e.vertexA) || !hasCorner(faces, e.faceA, e.vertexB)
                    || e.faceB.map { !hasCorner(faces, $0, e.vertexA) || !hasCorner(faces, $0, e.vertexB) } ?? false
            }
            badEdges += before - objects[o].edges.count
        }
        if var u = unfolding {
            for p in u.parts.indices {
                let part = u.parts[p]
                let b = part.bounds
                guard objects.indices.contains(part.object),
                      [b.x, b.y, b.width, b.height].allSatisfy(\.isFinite) else {
                    badLines += max(1, part.lines.count)
                    u.parts[p].lines = []
                    u.parts[p].object = objects.indices.contains(part.object) ? part.object : -1
                    u.parts[p].bounds = MMRect(x: 0, y: 0, width: 0, height: 0)
                    continue
                }
                let faces = objects[part.object].faces
                u.parts[p].lines.removeAll { l in
                    // A line of another part would be drawn at the wrong place.
                    !hasCorner(faces, l.first.face, l.first.vertex) || faces[l.first.face].part != p
                        || l.second.map { !hasCorner(faces, $0.face, $0.vertex) || faces[$0.face].part != p } ?? false
                }
                badLines += part.lines.count - u.parts[p].lines.count
                unknownTypes += u.parts[p].lines.filter { !(0...3).contains($0.type) }.count
            }
            unfolding = u
        }
        if badFaces > 0 { warnings.append(.invalidFaces(badFaces)) }
        if badEdges > 0 { warnings.append(.invalidEdges(badEdges)) }
        if badLines > 0 { warnings.append(.invalidLines(badLines)) }
        if unknownTypes > 0 { warnings.append(.unknownLineTypes(unknownTypes)) }
    }

    private static func hasCorner(_ faces: [Face], _ face: Int, _ vertex: Int) -> Bool {
        faces.indices.contains(face) && faces[face].corners.contains { $0.vertex == vertex }
    }
}

private extension SIMD2<Double> { var isFinite: Bool { x.isFinite && y.isFinite } }
private extension SIMD3<Double> { var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite } }
