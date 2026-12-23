import CoreGraphics
import Foundation
import PDORender
import Testing
import simd
@testable import PDOKit

private func load(_ configure: (inout PDOBuilder) -> Void = { _ in }) throws
    -> (doc: PDODocument, geometry: PatternGeometry, layout: PageLayout, plan: AssemblyPlan) {
    var b = PDOBuilder()
    configure(&b)
    let d = try PDOParser.parse(b.make()), g = PatternGeometry(document: d)
    return (d, g, PageLayout(document: d, geometry: g), AssemblyPlan(document: d, geometry: g))
}

@Suite struct GeometryTests {
    /// The builder's faces have +z normals and run clockwise on the page, so the page shows their
    /// back: bending towards +z folds away from the viewer.
    @Test func foldDirectionFollowsThe3DAngle() throws {
        func fold(_ bend: Double) throws -> PatternGeometry.Segment {
            try #require(try load { $0.bend = bend }.geometry.parts[0].segments.first { $0.vertexA == 2 && $0.vertexB == 3 })
        }
        #expect(try fold(.pi / 2).kind == .mountain)
        #expect(try fold(-.pi / 2).kind == .valley)
        #expect(try !fold(.pi / 2).isHidden)
        #expect(try fold(0.01).isHidden) // flatter than the file's 175 degree limit
    }

    /// The flap ends up on the neighbouring face, so it bends like a fold between the two would.
    @Test(arguments: [90.0, -90, 45, -45]) func flapsFoldLikeTheEdgeTheyClose(degrees: Double) throws {
        let bend = degrees * .pi / 180
        let fold = try #require(try load { $0.bend = bend }.geometry.parts[0].segments.first { $0.vertexA == 2 && $0.vertexB == 3 })
        var doc = try load { $0.bend = bend; $0.partOfQuad = [0, 1] }.doc
        doc.objects[0].faces[0].corners[1].hasFlap = true // the edge from vertex 2 to 3
        let part = PatternGeometry(document: doc).parts[0]
        #expect(part.flaps.count == 2)
        #expect(part.segments.first { $0.vertexA == 2 && $0.vertexB == 3 }?.kind == fold.kind)
        // An open edge has no neighbour to follow.
        #expect(part.segments.first { $0.vertexA == 0 && $0.vertexB == 2 }?.kind == .mountain)
    }

    @Test func explicitLineTypesBeatTheAngle() throws {
        var doc = try load().doc
        let fold = try #require(doc.unfolding!.parts[0].lines.firstIndex { $0.second != nil })
        func kind(type: Int, isHidden: Bool = false) -> (PatternGeometry.SegmentKind, Bool) {
            doc.unfolding!.parts[0].lines[fold].type = type
            doc.unfolding!.parts[0].lines[fold].isHidden = isHidden
            let s = PatternGeometry(document: doc).parts[0].segments[fold]
            return (s.kind, s.isHidden)
        }
        #expect(kind(type: 0) == (.mountain, false))
        #expect(kind(type: 1) == (.mountain, false))
        #expect(kind(type: 2) == (.valley, false))
        #expect(kind(type: 3).1)
        #expect(kind(type: 2, isHidden: true).1)
    }

    /// Four differently coloured quarters, so that a mirrored or turned picture is noticed.
    @Test func texturesKeepTheirOrientation() throws {
        let colours: [[UInt8]] = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]] // top row, bottom row
        var doc = try load { $0.scale = 40; $0.origin = (0, 0) }.doc
        doc.materials[0].texture = Texture(width: 2, height: 2, rgb: Data(colours.flatMap { $0 }))
        for shift in [0.0, 3, -2] { // textures repeat
            for f in doc.objects[0].faces.indices { for c in doc.objects[0].faces[f].corners.indices { doc.objects[0].faces[f].corners[c].uv += SIMD2(shift, -shift) } }
            let renderer = PatternRenderer(document: doc, geometry: PatternGeometry(document: doc))
            var px = [UInt8](repeating: 255, count: 40 * 40 * 4)
            px.withUnsafeMutableBytes { p in
                let c = CGContext(data: p.baseAddress, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.translateBy(x: 0, y: 40)
                c.scaleBy(x: 1, y: -1)
                renderer.draw(in: c, area: MMRect(x: 0, y: 0, width: 40, height: 40))
            }
            // Corners of the first face, which has texture coordinates 0...1 running with the page.
            for (i, (x, y)) in [(4, 4), (36, 4), (4, 36), (36, 36)].enumerated() {
                let at = (y * 40 + x) * 4
                #expect(zip(px[at..<at + 3], colours[i]).allSatisfy { abs(Int($0) - Int($1)) < 12 }, "corner \(i), shift \(shift)")
            }
        }
    }

    @Test func pointsAreInPageMillimetres() throws {
        let part = try load().geometry.parts[0]
        #expect(part.faces[1].points[1] == SIMD2(25, 5))
        #expect(part.area == 200)
        // The 3 mm flap sits outside the face, above its top edge.
        #expect(part.flaps[0].map { ($0 * 1000).rounded(.toNearestOrEven) / 1000 }
            == [SIMD2(5, 5), SIMD2(8, 2), SIMD2(12, 2), SIMD2(15, 5)])
    }

    @Test func shortEdgesGetPointedFlaps() {
        let c = Corner(vertex: 0, position: .zero, uv: .zero, hasFlap: true, flapHeight: 10,
                       flapAngleStart: .pi / 4, flapAngleEnd: .pi / 4)
        let f = PatternGeometry.flap(c, SIMD2(0, 0), SIMD2(4, 0), clockwise: true)!
        #expect(simd_distance(f[1], SIMD2(2, -2)) < 1e-9)
        #expect(simd_distance(f[2], SIMD2(2, -2)) < 1e-9)
    }

    @Test func concaveFacesAreCovered() {
        let arrow = [SIMD2(0.0, 0), SIMD2(4, 0), SIMD2(4, 4), SIMD2(2, 1), SIMD2(0, 4)]
        for shape in [arrow, arrow.reversed()] {
            let covered = triangulate(shape).reduce(0) { $0 + abs(signedArea([shape[$1.0], shape[$1.1], shape[$1.2]])) }
            #expect(abs(covered - abs(signedArea(shape))) < 1e-9)
        }
    }

    @Test func pagesTileThePrintableArea() throws {
        let one = try load().layout
        #expect(one.pages == [.init(column: 0, row: 0)])
        #expect((one.printableWidth, one.printableHeight) == (180, 277))
        // Crosses the border between two sheets, and a part moved left of the paper.
        #expect(try load { $0.origin.x = 170 }.layout.pages.map(\.column) == [0, 1])
        let off = try load { $0.origin.x = -500 }.layout
        #expect(off.pages.map(\.isOffSheet) == [false, true]) // the text block stays on sheet one
        #expect(off.pageOfPart == [1])
        // Every sheet is known, the one with the middle of the part being the main one.
        let wide = try load { $0.origin.x = 175; $0.scale = 20 }.layout
        #expect((wide.pageOfPart, wide.pagesOfPart) == ([1], [[0, 1]]))
    }

    @Test func absurdCoordinatesDoNotCreatePages() throws {
        let l = try load { $0.origin.x = 1e300 }.layout
        #expect(l.pageOfPart == [nil])
        #expect(l.pages.count == 1)
        // One part as large as hundreds of sheets.
        #expect(try load { $0.scale = 1e4 }.layout.pages.count == 1)
    }

    /// Whatever cannot be seen on the printed pattern has to be announced.
    @Test func missingPartsAreReported() throws {
        func gaps(_ configure: (inout PDOBuilder) -> Void = { _ in }, _ change: (inout PDODocument) -> Void = { _ in }) throws -> [PDOWarning] {
            var d = try load(configure).doc
            change(&d)
            let g = PatternGeometry(document: d)
            return d.gaps(geometry: g, layout: PageLayout(document: d, geometry: g), plan: AssemblyPlan(document: d, geometry: g))
        }
        #expect(try gaps() == [])
        #expect(try gaps { $0.origin.x = -500 } == [.partsOffSheet(1)])
        #expect(try gaps { $0.origin.x = 1e300 } == [.partsWithoutSheet(1)])
        #expect(try gaps({ $0.partOfQuad = [0, 1] }, { $0.objects[0].faces[1].part = nil }) == [.facesWithoutPart(1)])
        #expect(try gaps({ _ in }, { $0.unfolding!.parts[0].lines.removeAll { $0.second != nil } }) == [.unresolvedEdges(1)])
    }

    @Test func pdfIsExactlyLifeSize() throws {
        let r = try load { $0.scale = 100 }
        let renderer = PatternRenderer(document: r.doc, geometry: r.geometry)
        let data = try #require(PDFExporter.data(renderer: renderer, layout: r.layout, pages: r.layout.pages))
        let pdf = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(pdf.numberOfPages == r.layout.pages.count)
        let box = pdf.page(at: 1)!.getBoxRect(.mediaBox)
        #expect(abs(box.width - 595.276) < 0.01 && abs(box.height - 841.89) < 0.01)

        // Rasterise at 10 px/mm and measure the 100 mm high left edge at x = 15 + 5 mm.
        let w = 2100, h = 2970
        var px = [UInt8](repeating: 255, count: w * h)
        px.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            c.scaleBy(x: Double(w) / box.width, y: Double(h) / box.height)
            c.drawPDFPage(pdf.page(at: 1)!)
        }
        let dark = (0..<h).filter { y in (199...200).contains { px[y * w + $0] < 128 } }
        #expect(abs(Double(dark.last! - dark.first!) - 1000) <= 3)
        #expect(abs(dark.first! - 150) <= 2) // 10 mm margin + 5 mm origin
    }
}

@Suite struct AssemblyTests {
    @Test func foldedPartNeedsNoGlue() throws {
        let plan = try load().plan
        #expect(plan.steps == [AssemblyStep(part: 0, group: 0, joins: [])])
    }

    /// A strip cut into parts must be built outwards from its largest part, never leaving a gap.
    @Test(arguments: [[0, 1, 2, 3, 4], [0, 1, 1, 1, 2, 3], [0, 0, 1, 2, 2, 2]])
    func everyPartOnceAndAlwaysAttached(partOfQuad: [Int]) throws {
        let (_, geometry, _, plan) = try load { $0.partOfQuad = partOfQuad; $0.quads = partOfQuad.count }
        let count = partOfQuad.max()! + 1
        #expect(plan.steps.map(\.part).sorted() == Array(0..<count))
        #expect(plan.groups.count == 1)
        #expect(geometry.parts[plan.steps[0].part].area == geometry.parts.map(\.area).max())
        var placed: Set = [plan.steps[0].part]
        for step in plan.steps.dropFirst() {
            #expect(!step.joins.isEmpty)
            #expect(step.joins.allSatisfy { $0.part == step.part && placed.contains($0.otherPart) })
            placed.insert(step.part)
        }
        #expect(plan.steps.flatMap(\.joins).count == count - 1)
        #expect(plan.stepOfPart.compactMap { $0 }.count == count)
    }

    /// Matching numbers are the whole point: each join must label the same edge on both parts.
    @Test func bothSidesOfAJoinCarryTheSameLabel() throws {
        let (doc, geometry, _, plan) = try load { $0.partOfQuad = [0, 1, 2]; $0.quads = 3 }
        for step in plan.steps {
            let marks = AssemblyMarks.pattern(step, geometry: geometry)
            #expect(marks.count == step.joins.count * 2)
            for (i, join) in step.joins.enumerated() {
                let pair = marks.filter { $0.label == AssemblyMarks.label(i) }
                #expect(pair.count == 2)
                #expect(pair[0].color == pair[1].color)
                // Same length on paper, on two different parts.
                #expect(abs(simd_distance(pair[0].a, pair[0].b) - simd_distance(pair[1].a, pair[1].b)) < 1e-9)
                #expect(pair[0].a != pair[1].a)
                #expect(doc.objects[join.object].faces[join.face].part == join.part)
                #expect(doc.objects[join.object].faces[join.otherFace].part == join.otherPart)
            }
        }
    }

    /// Two quads that share an edge and a part, but are cut apart there, close on themselves.
    @Test func cutInsideOnePartIsASelfJoin() throws {
        var (doc, _, _, _) = try load()
        let fold = try #require(doc.unfolding!.parts[0].lines.firstIndex { $0.second != nil })
        let other = doc.unfolding!.parts[0].lines[fold].second!
        doc.unfolding!.parts[0].lines[fold].second = nil
        // Cut on one side only: the file is damaged, and "glue here" could be wrong.
        let half = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc))
        #expect((half.steps[0].joins.count, half.unresolvedEdges) == (0, 1))
        doc.unfolding!.parts[0].lines.append(PatternLine(isHidden: false, type: 0, first: other, second: nil))
        let plan = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc))
        #expect(plan.steps.count == 1)
        #expect(plan.steps[0].joins.map(\.isSelfJoin) == [true])
        #expect(plan.unresolvedEdges == 0)
    }

    struct SheetCase: Sendable { var rows: [String], order: [Int] }
    static let sheets: [SheetCase] = [
        SheetCase(rows: ["AAABB", "AAA.B", "CC..."], order: [0, 2, 1]), // B is larger, but C is held by two edges
        SheetCase(rows: ["BBBCC", "BBB.C", "AA..."], order: [1, 0, 2]), // same shape, other letters
        SheetCase(rows: ["AAAB", "AAAC", "...C"], order: [0, 2, 1]), // one edge each, so the larger one
        SheetCase(rows: ["AABC", "AA.D", "...D"], order: [0, 1, 2, 3]),
    ]

    /// The next part is the one held by the most edges, not the largest or the first in the file.
    @Test(arguments: sheets) func partsHeldByMostEdgesComeNext(sheet: SheetCase) {
        let doc = Models.sheet(sheet.rows), plan = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc))
        #expect(plan.steps.map(\.part) == sheet.order)
        #expect(plan.unresolvedEdges == 0)
        // Each step lists every edge to the parts already placed.
        var placed = Set<Int>(), glued = 0
        for step in plan.steps {
            #expect(step.joins.allSatisfy { placed.contains($0.otherPart) })
            placed.insert(step.part)
            glued += step.joins.count
        }
        let faces = doc.objects[0].faces
        let between = doc.objects[0].edges.filter { e in
            guard let other = e.faceB else { return false }
            return faces[e.faceA].part != faces[other].part
        }
        #expect(glued == between.count)
    }

    @Test func unconnectedPartsBecomeSeparateGroups() throws {
        var (doc, _, _, _) = try load { $0.partOfQuad = [0, 1, 2]; $0.quads = 3 }
        doc.objects[0].edges = []
        let plan = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc))
        #expect(plan.groups.map(\.steps) == [0..<1, 1..<2, 2..<3])
        #expect(plan.steps.allSatisfy { $0.joins.isEmpty })
    }

    @Test func modelWithoutPatternHasNoSteps() throws {
        #expect(try load { $0.hasUnfolding = false }.plan.steps.isEmpty)
    }
}
