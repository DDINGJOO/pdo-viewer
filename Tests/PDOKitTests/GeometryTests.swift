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
    }

    @Test func absurdCoordinatesDoNotCreatePages() throws {
        let l = try load { $0.origin.x = 1e300 }.layout
        #expect(l.pageOfPart == [nil])
        #expect(l.pages.count == 1)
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
        doc.unfolding!.parts[0].lines.removeAll { $0.second != nil }
        let plan = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc))
        #expect(plan.steps.count == 1)
        #expect(plan.steps[0].joins.map(\.isSelfJoin) == [true])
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
