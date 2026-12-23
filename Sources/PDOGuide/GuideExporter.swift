import AppKit
import PDOKit
import PDORender
import simd

/// Writes the assembly plan as a printable A4 manual.
package final class GuideExporter {
    package enum Failure: Error { case nothingToBuild, noGraphics, cannotWrite }

    private let pattern: LoadedPattern
    private let options: GuideOptions
    private let text: GuideText
    private let title: String
    private let camera: Snapshots
    private var plan: AssemblyPlan { pattern.plan }
    private let partsOfGroup: [Set<Int>]

    private var ctx: CGContext!
    private var page = 0
    private var outline: [[String: Any]] = []

    private static let paper = CGSize(width: 595, height: 842)
    private static let margin = 34.0
    private var width: Double { Self.paper.width - 2 * Self.margin }
    private static let accent = NSColor(srgbRed: 0.85, green: 0.45, blue: 0, alpha: 1)
    private static let grey = NSColor(white: 0.4, alpha: 1)
    /// Pixels per point in 3D pictures, about 220 per inch.
    private static let sharpness = 3.0

    package init(_ pattern: LoadedPattern, title: String, options: GuideOptions = GuideOptions(), text: GuideText) throws {
        guard !pattern.plan.steps.isEmpty else { throw Failure.nothingToBuild }
        try options.check(pattern.layout)
        guard let camera = Snapshots(ModelScene(pattern)) else { throw Failure.noGraphics }
        (self.pattern, self.options, self.text, self.camera) = (pattern, options, text, camera)
        self.title = options.title ?? title
        partsOfGroup = pattern.plan.groups.map { g in Set(g.steps.map { pattern.plan.steps[$0].part }) }
    }

    /// - Parameter progress: gets values up to 1 while working. Throwing from it stops the export.
    package func data(progress: (Double) throws -> Void = { _ in }) throws -> Data {
        let output = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.paper)
        guard let consumer = CGDataConsumer(data: output), let ctx = CGContext(
            consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: title] as CFDictionary) else {
            throw Failure.cannotWrite
        }
        self.ctx = ctx
        do {
            cover()
            overview()
            for s in plan.sections.indices {
                try section(s, progress: { try progress($0 / Double(self.plan.steps.count)) })
            }
            try maps(progress: progress)
        } catch {
            endPage()
            ctx.closePDF()
            throw error
        }
        endPage()
        // With a title on the root, Core Graphics writes no bookmarks at all.
        CGPDFContextSetOutline(ctx, [kCGPDFOutlineChildren as String: outline] as CFDictionary)
        ctx.closePDF()
        return output as Data
    }

    // MARK: Pages

    private func beginPage(_ heading: String?, bookmark: String? = nil) {
        endPage()
        ctx.beginPDFPage(nil)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: Self.paper.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        page += 1
        if let bookmark {
            outline.append([kCGPDFOutlineTitle as String: bookmark, kCGPDFOutlineDestination as String: page])
        }
        if let heading {
            write(heading, 13, .bold, CGRect(x: Self.margin, y: 20, width: width, height: 18))
            line(CGPoint(x: Self.margin, y: 41), CGPoint(x: Self.margin + width, y: 41), Self.accent, 1.2)
        }
        write("\(title)  ·  \(page)", 8, .regular, CGRect(x: Self.margin, y: 820, width: width, height: 12), Self.grey, .right)
    }

    private func endPage() {
        guard page > 0 else { return }
        NSGraphicsContext.current = nil
        ctx.restoreGState()
        ctx.endPDFPage()
    }

    private func cover() {
        beginPage(nil)
        var size = 26.0
        while size > 10, height(title, size, .bold) > 68 { size -= 1 } // two lines
        let top = 40 + paragraph(title, size, 40, .bold) + 4
        write(text.subtitle, 15, .medium, CGRect(x: Self.margin, y: top, width: width, height: 20), Self.accent)
        let printed = pattern.layout.pages.filter { !$0.isOffSheet }.count
        write(text.counts(sections: plan.sections.count, blocks: plan.groups.count, parts: plan.steps.count, sheets: printed),
              10, .regular, CGRect(x: Self.margin, y: top + 22, width: width, height: 14), Self.grey)
        wholeModel(CGRect(x: Self.margin, y: top + 42, width: width, height: 522 - top - 42))
        var y = 536.0
        write(text.howToRead, 12, .bold, CGRect(x: Self.margin, y: y, width: width, height: 16)); y += 19
        for (i, s) in text.howTo(camera.model.highlight).enumerated() { y += paragraph("\(i + 1).  \(s)", 9.5, y) + 3 }
        y = legend(y + 2)
        func add(_ s: String, _ size: Double, _ weight: NSFont.Weight, _ color: NSColor, gap: Double) {
            if y + height(s, size, weight) > 812 { beginPage(title); y = 50 }
            y += paragraph(s, size, y, weight, color) + gap
        }
        for note in options.notes ?? [] { add("•  \(note)", 9.5, .semibold, .black, gap: 3) }
        y += 4
        add(text.disclaimer, 8.5, .regular, Self.grey, gap: 6)
        for line in text.warnings(pattern.warnings) { add("•  \(line)", 8.5, .semibold, .systemRed, gap: 2) }
    }

    private func legend(_ y: Double) -> Double {
        var x = Self.margin + 14
        for (dash, name) in [([], text.cutLine), (PatternRenderer.mountainDash, text.mountainLine), (PatternRenderer.valleyDash, text.valleyLine)] {
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: dash.map { $0 * 2.6 })
            line(CGPoint(x: x, y: y + 7), CGPoint(x: x + 34, y: y + 7), .black, 0.9)
            ctx.restoreGState()
            write(name, 9, .regular, CGRect(x: x + 40, y: y, width: 130, height: 13))
            x += 165
        }
        return y + 20
    }

    private func wholeModel(_ r: CGRect) {
        let all = Set(plan.steps.map(\.part)), points = camera.model.points(all)
        camera.model.show(plain: all)
        for (i, view) in bothSides.enumerated() {
            let box = CGRect(x: r.minX + Double(i) * r.width / 2, y: r.minY, width: r.width / 2, height: r.height).insetBy(dx: 4, dy: 0)
            picture(view, points, box)
            write(side(view), 9, .regular, CGRect(x: box.minX, y: box.maxY - 12, width: box.width, height: 12), Self.grey, .center)
        }
    }

    private var usualView: Viewpoint?
    private var turn: Double { options.frontAngle ?? 0 }
    private var bothSides: [Viewpoint] { [.front(turn), .back(turn)] }
    private func side(_ v: Viewpoint) -> String { text.side(back: v.isFromBehind, known: options.frontAngle != nil) }

    private func name(_ s: Int) -> String {
        plan.sections[s].requested.flatMap { options.sections?[$0].title } ?? text.section(s + 1)
    }

    private func range(_ s: Int) -> String {
        let g = plan.sections[s].groups
        return text.range(g.lowerBound + 1, g.upperBound)
    }

    private func overview() {
        let all = Set(plan.steps.map(\.part)), points = camera.model.points(all)
        let columns = 3, rows = 4, w = width / Double(columns), h = 190.0
        for s in plan.sections.indices { autoreleasepool {
            let cell = s % (columns * rows)
            if cell == 0 { beginPage(text.overview, bookmark: s == 0 ? text.overview : nil) }
            let r = CGRect(x: Self.margin + Double(cell % columns) * w, y: 50 + Double(cell / columns) * h, width: w, height: h).insetBy(dx: 4, dy: 3)
            let mine = plan.sections[s].groups.reduce(into: Set<Int>()) { $0.formUnion(partsOfGroup[$1]) }
            camera.model.show(plain: [], current: mine, ghost: all.subtracting(mine))
            frame(r)
            picture(.front(turn), points, CGRect(x: r.minX + 4, y: r.minY + 30, width: r.width - 8, height: r.height - 34))
            write("\(s + 1). \(name(s))", 10.5, .bold, CGRect(x: r.minX + 6, y: r.minY + 4, width: r.width - 12, height: 14))
            write(range(s), 8.5, .regular, CGRect(x: r.minX + 6, y: r.minY + 18, width: r.width - 12, height: 12), Self.accent)
        } }
    }

    // MARK: Section

    private func section(_ s: Int, progress: (Double) throws -> Void) throws {
        let groups = plan.sections[s].groups
        let mine = groups.reduce(into: Set<Int>()) { $0.formUnion(partsOfGroup[$1]) }
        let heading = "\(s + 1). \(name(s))  (\(range(s)))"
        beginPage(heading, bookmark: heading)
        var top = 50.0
        if let note = plan.sections[s].requested.flatMap({ options.sections?[$0].note }) {
            var size = 10.5
            while size > 2, height(note, size, .semibold) > 750 { size *= 0.95 } // one page
            top += paragraph(note, size, top, .semibold) + 6
            if top > 250 { beginPage(heading); top = 50 } // the pictures need room
        }
        if groups.count > 1 {
            // Many blocks need the whole page to stay apart.
            let bottom = groups.count > 15 ? 808.0 : 560
            top += paragraph(text.exploded, 9, top, .regular, Self.grey) + 4
            autoreleasepool { exploded(groups, CGRect(x: Self.margin, y: top, width: width, height: bottom - top)) }
            top = bottom + 10
            if bottom > 600 { beginPage(heading); top = 50 }
        }
        // Finished section from both sides.
        camera.model.show(plain: mine)
        let points = camera.model.points(mine), half = (width - 8) / 2
        for (i, view) in bothSides.enumerated() {
            let r = top < 100
                ? CGRect(x: Self.margin, y: top + Double(i) * (754 - top + 58) / 2, width: width, height: (754 - top) / 2 + 20)
                : CGRect(x: Self.margin + Double(i) * (half + 8), y: top, width: half, height: 808 - top)
            frame(r)
            autoreleasepool { _ = picture(view, points, r.insetBy(dx: 8, dy: 16)) }
            write("\(text.done) · \(side(view))", 9, .semibold, CGRect(x: r.minX + 6, y: r.minY + 4, width: r.width, height: 12), Self.grey)
        }

        usualView = nil
        let perPage = 4
        var row = perPage
        var placed = Set<Int>()
        for g in groups {
            for i in plan.groups[g].steps {
                autoreleasepool {
                    // A part with much to say gets the space of several rows, at most a whole page.
                    var words = words(i), rows = Self.rows(for: height(words))
                    while rows > perPage, words[0].size > 2 {
                        for n in words.indices { words[n].size *= 0.95 }
                        rows = Self.rows(for: height(words))
                    }
                    rows = min(rows, perPage)
                    if row + rows > perPage { beginPage(heading); row = 0 }
                    step(i, words, placed: placed, section: mine, CGRect(
                        x: Self.margin, y: 48 + Double(row) * Self.rowHeight, width: width, height: Double(rows) * Self.rowHeight - 6))
                    row += rows
                }
                try progress(Double(i + 1))
            }
            placed.formUnion(partsOfGroup[g])
        }
    }

    private func exploded(_ groups: Range<Int>, _ r: CGRect) {
        let boxes = groups.map { g -> (centre: SIMD3<Double>, size: Double) in
            let (low, high) = Self.box(camera.model.points(partsOfGroup[g]))
            return ((low + high) / 2, simd_distance(low, high))
        }
        let all = groups.reduce(into: Set<Int>()) { $0.formUnion(partsOfGroup[$1]) }
        let (low, high) = Self.box(camera.model.points(all)), middle = (low + high) / 2
        // Pieces move straight away from the middle of the section, spreading over the paper's plane.
        let view = Viewpoint.front(turn)
        var offsets: [Int: SIMD3<Double>] = [:], moved: [SIMD3<Double>] = [], centres: [SIMD3<Double>] = []
        for (g, box) in zip(groups, boxes) {
            let out = box.centre - middle
            let shift = view.right * simd_dot(out, view.right) * 1.6 + view.up * simd_dot(out, view.up) * 1.1
            for p in partsOfGroup[g] { offsets[p] = shift }
            moved += camera.model.points(partsOfGroup[g]).map { $0 + shift }
            centres.append(box.centre + shift)
        }
        camera.model.show(plain: all)
        camera.model.move(offsets)
        let place = picture(view, moved, r)
        camera.model.move([:])
        guard let place else { return }
        let exact = centres.map(place), shown = Self.apart(exact, by: 14)
        for (p, q) in zip(exact, shown) where hypot(p.x - q.x, p.y - q.y) > 7 { line(p, q, Self.accent, 0.7) }
        for (g, p) in zip(groups, shown) { number(g + 1, at: p, 8) }
    }

    /// Pushes points away from each other until they are at least `distance` apart.
    static func apart(_ points: [CGPoint], by distance: Double) -> [CGPoint] {
        var p = points
        for _ in 0..<200 {
            var moved = false
            for i in p.indices { for j in p.indices where j > i {
                var dx = p[j].x - p[i].x, dy = p[j].y - p[i].y
                if dx == 0 && dy == 0 { dx = 0.01 * Double(j - i) + 0.01; dy = 0.01 }
                let d = hypot(dx, dy)
                guard d < distance - 0.01 else { continue }
                let push = (distance - d) / 2 / d
                p[i].x -= dx * push; p[i].y -= dy * push
                p[j].x += dx * push; p[j].y += dy * push
                moved = true
            } }
            if !moved { break }
        }
        return p
    }

    private static let rowHeight = 190.0, wordsWidth = 118.0, wordsTop = 37.0
    private static func rows(for height: Double) -> Int { Int(((wordsTop + height + 12) / rowHeight).rounded(.up)) }

    private struct Words {
        var text: String, weight = NSFont.Weight.regular, color = NSColor.black, size = 8.5
        var gap: Double { 0.35 * size }
    }
    private func height(_ words: [Words]) -> Double {
        words.reduce(0) { $0 + height($1.text, $1.size, $1.weight, width: Self.wordsWidth) + $1.gap }
    }

    /// Everything written beside the pictures of a step.
    private func words(_ i: Int) -> [Words] {
        let step = plan.steps[i], group = plan.groups[step.group].steps
        var words = [Words(text: sheet(step.part), weight: .semibold),
                     Words(text: pattern.partName(step.part), color: Self.grey, size: 7.5)]
        if group.count > 1 { words.insert(Words(text: text.part(i - group.lowerBound + 1, of: group.count), weight: .semibold), at: 0) }
        words += instructions(step).map { Words(text: $0) }
        // What has to be done before the block is closed must be read before its first part is glued.
        for (line, important) in text.surroundings(of: step.group, in: plan) where i == group.upperBound - 1 || (important && i == group.lowerBound) {
            words.append(Words(text: line, weight: important ? .bold : .regular, color: important ? .systemRed : .black))
        }
        return words
    }

    /// One row of the manual: paper part, finished block so far, and its place in the section.
    private func step(_ i: Int, _ words: [Words], placed: Set<Int>, section mine: Set<Int>, _ r: CGRect) {
        let step = plan.steps[i], g = step.group, group = plan.groups[g]
        frame(r)
        let column = CGRect(x: r.minX + 8, y: r.minY + 6, width: Self.wordsWidth, height: r.height - 12)
        let title = group.steps.count > 1 ? "\(g + 1)-\(i - group.steps.lowerBound + 1)" : "\(g + 1)"
        write(title, 24, .bold, CGRect(x: column.minX, y: column.minY, width: column.width, height: 29), Self.accent)
        if let color = paperColor(step.part) {
            ctx.setFillColor(color.cgColor)
            ctx.setStrokeColor(CGColor(gray: 0.5, alpha: 1))
            ctx.setLineWidth(0.5)
            ctx.addRect(CGRect(x: column.maxX - 12, y: column.minY + 10, width: 11, height: 11))
            ctx.drawPath(using: .fillStroke)
        }
        var y = r.minY + Self.wordsTop
        for w in words { y += paragraph(w.text, w.size, y, w.weight, w.color, x: column.minX, width: column.width) + w.gap }

        // Pictures
        let shares = [0, 0.34, 0.64, 1.0], w = r.width - 134, h = r.height - 8
        func cell(_ n: Int) -> CGRect {
            CGRect(x: r.minX + 132 + shares[n] * w, y: r.minY + 4, width: (shares[n + 1] - shares[n]) * w, height: h)
        }
        paperPart(step, cell(0).insetBy(dx: 4, dy: 4))
        let built = Set(plan.steps[group.steps.lowerBound..<i].map(\.part)), current: Set = [step.part]
        let points = camera.model.points(built.union(current))
        camera.model.show(plain: built, current: current, colorless: true)
        let near = camera.best(fitting: points, among: Viewpoint.all(turn), usual: .front(turn))
        camera.model.show(plain: built, current: current, joints: step)
        picture(near, points, cell(1).insetBy(dx: 6, dy: 10))
        if near.isFromBehind { caption(side(near), cell(1)) }
        let block = built.union(current)
        camera.model.show(plain: placed, current: block, colorless: true)
        let around = camera.model.points(mine), far = camera.best(fitting: around, among: Viewpoint.all(turn), usual: usualView ?? .front(turn))
        usualView = far
        camera.model.show(plain: placed, current: block, ghost: mine.subtracting(placed).subtracting(block))
        picture(far, around, cell(2).insetBy(dx: 4, dy: 10))
        if far.isFromBehind { caption(side(far), cell(2)) }
    }

    /// Colour covering most of the part, `nil` for textured or uncoloured paper.
    private func paperColor(_ part: Int) -> RGBA? {
        var area: [Int: Double] = [:]
        for f in pattern.geometry.parts[part].faces { if let m = f.material { area[m, default: 0] += abs(signedArea(f.points)) } }
        guard let m = area.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key,
              pattern.document.materials[m].texture == nil else { return nil }
        return pattern.document.materials[m].color3D
    }

    private func sheet(_ part: Int) -> String {
        if let place = options.places?[String(part + 1)] { return place }
        let numbers = pattern.pageNumbers(part)
        return numbers.isEmpty ? text.noSheet : numbers.map(sheetName).joined(separator: ", ")
    }

    private func sheetName(_ n: Int) -> String {
        options.sheets?[String(n)] ?? (pattern.layout.pages[n - 1].isOffSheet ? text.offSheet(n) : text.sheet(n))
    }

    private func instructions(_ step: AssemblyStep) -> [String] {
        if step.joins.isEmpty { return [text.fold] }
        var lines: [String] = []
        let numbered = Array(step.joins.enumerated())
        let others = Dictionary(grouping: numbered.filter { !$0.element.isSelfJoin }, by: { $0.element.otherPart })
        func label(_ part: Int) -> String {
            let s = plan.stepOfPart[part]!, g = plan.steps[s].group
            return "\(g + 1)-\(s - plan.groups[g].steps.lowerBound + 1)"
        }
        for part in others.keys.sorted(by: { plan.stepOfPart[$0]! < plan.stepOfPart[$1]! }) {
            lines.append(text.glueTo(Self.ranges(others[part]!.map { $0.offset + 1 }), label(part)))
        }
        let own = numbered.filter { $0.element.isSelfJoin }.map { $0.offset + 1 }
        if !own.isEmpty { lines.append(text.glueSelf(Self.ranges(own))) }
        return lines
    }

    private static func ranges(_ n: [Int]) -> String {
        var parts: [ClosedRange<Int>] = []
        for i in n.sorted() {
            if let last = parts.last, last.upperBound + 1 == i { parts[parts.count - 1] = last.lowerBound...i } else { parts.append(i...i) }
        }
        return parts.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }.joined(separator: ", ")
    }

    // MARK: Drawing

    /// The paper part enlarged or reduced to fit, with its numbered edges.
    private func paperPart(_ step: AssemblyStep, _ r: CGRect) {
        let b = pattern.geometry.parts[step.part].bounds
        guard b.width > 0 || b.height > 0 else { return }
        // Long strips are turned to use the space.
        let turned = (b.width > b.height) != (r.width > r.height) && max(b.width, b.height) > 1.3 * min(b.width, b.height)
        let (w, h) = turned ? (b.height, b.width) : (b.width, b.height)
        let k = min((r.width - 16) / max(w, 0.1), (r.height - 16) / max(h, 0.1), 3 * pointsPerMillimetre)
        ctx.saveGState()
        ctx.clip(to: r.insetBy(dx: -3, dy: -3))
        ctx.translateBy(x: r.midX, y: r.midY)
        if turned { ctx.rotate(by: .pi / 2) }
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -(b.x + b.width / 2), y: -(b.y + b.height / 2))
        var o = PatternRenderer.Options()
        o.lineWidth = 0.5 / k
        o.only = [step.part]
        o.marks = AssemblyMarks.pattern(step, geometry: pattern.geometry).filter { $0.part == step.part }
        o.markFontSize = 7 / k
        o.dashScale = 2.6 / k
        o.markTurn = turned ? -.pi / 2 : 0
        o.marksOutside = true
        pattern.renderer.draw(in: ctx, area: b, options: o)
        ctx.restoreGState()
    }

    private func maps(progress: (Double) throws -> Void) throws {
        let columns = 2, rows = 2, w = width / Double(columns), h = 378.0
        let layout = pattern.layout
        var count = 0
        for (n, sheet) in layout.pages.enumerated() {
            let parts = pattern.geometry.parts.indices.filter { layout.pagesOfPart[$0].contains(n) }
            guard !parts.isEmpty else { continue }
            try progress(1)
            let cell = count % (columns * rows)
            if cell == 0 {
                beginPage(text.maps, bookmark: count == 0 ? text.maps : nil)
                write(text.mapsNote, 9, .regular, CGRect(x: Self.margin, y: 46, width: width, height: 13), Self.grey)
            }
            count += 1
            let r = CGRect(x: Self.margin + Double(cell % columns) * w, y: 62 + Double(cell / columns) * h, width: w, height: h).insetBy(dx: 3, dy: 3)
            frame(r)
            write(sheetName(n + 1), 9, .bold, CGRect(x: r.minX + 6, y: r.minY + 4, width: r.width - 12, height: 12))
            let area = layout.area(of: sheet), box = CGRect(x: r.minX + 4, y: r.minY + 18, width: r.width - 8, height: r.height - 22)
            let k = min(box.width / area.width, box.height / area.height)
            ctx.saveGState()
            ctx.clip(to: box)
            ctx.translateBy(x: box.midX - area.width * k / 2, y: box.midY - area.height * k / 2)
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: -area.x, y: -area.y)
            var o = PatternRenderer.Options()
            o.lineWidth = 0.3 / k
            pattern.renderer.draw(in: ctx, area: area, options: o)
            ctx.restoreGState()
            for p in parts {
                guard let s = plan.stepOfPart[p] else { continue }
                let b = pattern.geometry.parts[p].bounds, g = plan.steps[s].group, group = plan.groups[g].steps
                // The middle of what is on this sheet; some parts reach over several.
                let x = (max(b.x, area.x) + min(b.maxX, area.maxX)) / 2, y = (max(b.y, area.y) + min(b.maxY, area.maxY)) / 2
                let at = CGPoint(x: box.midX - area.width * k / 2 + (x - area.x) * k,
                                 y: box.midY - area.height * k / 2 + (y - area.y) * k)
                badge(group.count > 1 ? "\(g + 1)-\(s - group.lowerBound + 1)" : "\(g + 1)", at: at, 6.5)
            }
        }
    }

    @discardableResult
    private func picture(_ view: Viewpoint, _ points: [SIMD3<Double>], _ r: CGRect) -> ((SIMD3<Double>) -> CGPoint)? {
        guard let shot = camera.take(view, fitting: points, width: Int(r.width * Self.sharpness), height: Int(r.height * Self.sharpness)) else { return nil }
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(Self.compressed(shot.image) ?? shot.image, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
        return { let p = shot.place($0); return CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height) }
    }

    /// PDF keeps JPEG data as it is, which makes the manual about ten times smaller.
    private static func compressed(_ image: CGImage) -> CGImage? {
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]),
              let provider = CGDataProvider(data: jpeg as CFData) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private func number(_ n: Int, at p: CGPoint, _ size: Double) { badge(String(n), at: p, size) }

    private func badge(_ s: String, at p: CGPoint, _ size: Double) {
        let a = attributes(size, .bold, .white, .center), w = max(size * 1.5, (s as NSString).size(withAttributes: a).width + size * 0.7), h = size * 1.5
        let r = CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
        ctx.setFillColor(Self.accent.cgColor)
        ctx.setStrokeColor(.white)
        ctx.setLineWidth(0.6)
        ctx.drawPath(using: .fillStroke)
        let th = (s as NSString).size(withAttributes: a).height
        (s as NSString).draw(in: CGRect(x: r.minX, y: r.midY - th / 2, width: w, height: th), withAttributes: a)
    }

    private func frame(_ r: CGRect) {
        ctx.setStrokeColor(CGColor(gray: 0.8, alpha: 1))
        ctx.setLineWidth(0.6)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.strokePath()
    }

    private func line(_ a: CGPoint, _ b: CGPoint, _ color: NSColor, _ width: Double) {
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.strokeLineSegments(between: [a, b])
    }

    private func caption(_ s: String, _ r: CGRect) {
        write(s, 7.5, .medium, CGRect(x: r.minX, y: r.maxY - 11, width: r.width, height: 10), Self.accent, .center)
    }

    private func attributes(_ size: Double, _ weight: NSFont.Weight, _ color: NSColor, _ alignment: NSTextAlignment) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style]
    }

    private func write(_ s: String, _ size: Double, _ weight: NSFont.Weight, _ r: CGRect, _ color: NSColor = .black, _ alignment: NSTextAlignment = .left) {
        (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes(size, weight, color, alignment))
    }

    private func height(_ s: String, _ size: Double, _ weight: NSFont.Weight, width w: Double? = nil) -> Double {
        (s as NSString).boundingRect(with: CGSize(width: w ?? width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                                     attributes: attributes(size, weight, .black, .left)).height.rounded(.up)
    }

    /// Writes wrapped text and returns its height.
    private func paragraph(_ s: String, _ size: Double, _ y: Double, _ weight: NSFont.Weight = .regular, _ color: NSColor = .black,
                           x: Double = margin, width w: Double? = nil) -> Double {
        let h = height(s, size, weight, width: w)
        (s as NSString).draw(with: CGRect(x: x, y: y, width: w ?? width, height: h), options: .usesLineFragmentOrigin,
                             attributes: attributes(size, weight, color, .left))
        return h
    }

    private static func box(_ points: [SIMD3<Double>]) -> (SIMD3<Double>, SIMD3<Double>) {
        points.reduce((SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }
}
