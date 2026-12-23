import Foundation
import Testing
import simd
@testable import PDOKit

private func plan(_ doc: PDODocument, sections: [[Int]] = []) -> AssemblyPlan {
    AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc), sections: sections)
}

/// Boxes by name, in the order in which they are built.
private func order(_ doc: PDODocument, sections: [[Int]] = []) -> [String] {
    plan(doc, sections: sections).steps.map { doc.objects[doc.unfolding!.parts[$0.part].object].name }
}

private typealias Box = Models.Box
private func cube(_ name: String, _ x: Double, _ y: Double, _ z: Double, _ size: Double, open: Bool = false) -> Box {
    Box(name: name, centre: SIMD3(x, y, z), size: SIMD3(repeating: size), isOpen: open)
}

@Suite struct OrderTests {
    /// Boxes in boxes must be built from the inside, whatever their order, size or position in the file.
    @Test(arguments: [[0, 1, 2], [2, 1, 0], [1, 2, 0], [0, 2, 1]], [1.0, 250])
    func nestedPiecesComeBeforeWhatEnclosesThem(shuffle: [Int], size: Double) {
        let boxes = [cube("inner", 0.1, 0, 0, 1), cube("middle", 0, 0, 0, 2), cube("outer", 0, 0.1, 0, 4)].map {
            var b = $0; b.centre = (b.centre + SIMD3(7, -3, 2)) * size; b.size *= size; return b
        }
        for turned in [nil, simd_quatd(angle: 0.7, axis: simd_normalize(SIMD3(1, 2, 3)))] {
            let doc = Models.boxes(shuffle.map { boxes[$0] }, scale: 10 / size, turned: turned)
            #expect(order(doc) == ["inner", "middle", "outer"])
            let p = plan(doc)
            #expect(p.groups[0].sitsIn[1]! > 0.9 && p.groups[0].sitsIn[2]! > 0.9)
            #expect(p.groups[2].sitsIn.isEmpty)
        }
    }

    /// Paper models are often open where another piece covers the hole.
    @Test func openBoxStillHoldsWhatIsInside() {
        #expect(order(Models.boxes([cube("cup", 0, 0, 0, 4, open: true), cube("ball", 0, -0.8, 0, 1)])) == ["ball", "cup"])
    }

    /// Pieces on the outside of a core come after it, although the file lists them first.
    @Test func coreComesBeforeWhatIsStuckOntoIt() {
        let knobs = [cube("left", -2.5, 0, 0, 1), cube("right", 2.5, 0, 0, 1), cube("top", 0, 2.5, 0, 1), cube("front", 0, 0, 2.5, 1)]
        let built = order(Models.boxes(knobs + [cube("core", 0, 0, 0, 4)]))
        #expect(built.first == "core")
        #expect(built.count == 5)
    }

    /// A piece in the gap between two shells has to go in before the second shell closes it.
    @Test func piecesAreInPlaceBeforeTheyAreShutIn() {
        let doc = Models.boxes([cube("shell", 0, 0, 0, 6), cube("core", 0, 0, 0, 2), cube("chip", 0, 1.5, 0, 0.8), cube("lamp", 0, 3.5, 0, 1)])
        let built = order(doc)
        #expect(built.firstIndex(of: "chip")! < built.firstIndex(of: "shell")!)
        #expect(built.firstIndex(of: "core")! < built.firstIndex(of: "shell")!)
        #expect(built.last == "lamp")
    }

    @Test func touchingIsMeasuredOnPaperNotInModelUnits() {
        // 0.3 mm and 3 mm apart on paper, for models drawn in very different units.
        for scale in [0.1, 10, 1000] {
            let mm = 1 / scale, a = Box(name: "a", centre: .zero, size: SIMD3(repeating: 20 * mm))
            func touch(_ gap: Double) -> [Int] {
                let b = Box(name: "b", centre: SIMD3((20 + gap) * mm, 0, 0), size: SIMD3(repeating: 20 * mm))
                return plan(Models.boxes([a, b], scale: scale)).groups[0].touching
            }
            #expect(touch(0.3) == [1])
            #expect(touch(3) == [])
        }
    }

    /// Two robots' worth of blocks far apart: nobody wants to jump between them.
    @Test func neighbourhoodsStayTogether() {
        var boxes: [Box] = []
        for i in 0..<20 {
            for (side, x) in [("L", -40.0), ("R", 40)] {
                boxes.append(cube("\(side)\(i)", x + Double(i % 3) * 1.01, Double(i / 9) * 1.01, Double(i / 3 % 3) * 1.01, 1))
            }
        }
        let doc = Models.boxes(boxes), p = plan(doc)
        #expect(p.sections.count == 2)
        #expect(p.sections.allSatisfy { $0.requested == nil })
        for s in p.sections {
            #expect(Set(s.groups.map { doc.objects[p.steps[p.groups[$0].steps.lowerBound].part].name.prefix(1) }).count == 1)
        }
        #expect(p.sections.map(\.groups) == [0..<20, 20..<40])
        #expect(p.groups.enumerated().allSatisfy { i, g in p.sections[g.section].groups.contains(i) })
    }

    @Test func requestedSectionsComeFirstAndInOrder() {
        let doc = Models.boxes([cube("a", 0, 0, 0, 1), cube("b", 5, 0, 0, 1), cube("c", 10, 0, 0, 1), cube("d", 15, 0, 0, 1)])
        let p = plan(doc, sections: [[3], [], [1, 0]])
        #expect(p.sections.map(\.requested) == [0, 2, nil]) // empty ones are left out
        #expect(p.sections.map(\.groups) == [0..<1, 1..<3, 3..<4])
        #expect(p.steps[0].part == 3)
        #expect(Set(p.steps[1...2].map(\.part)) == [0, 1])
        #expect(p.steps.map(\.part).sorted() == [0, 1, 2, 3])
    }

    /// Flat, collapsed and single pieces have no inside, but must still appear exactly once.
    @Test func degeneratePiecesAreKept() {
        let flat = Box(name: "flat", centre: .zero, size: SIMD3(1, 0, 1)), dot = Box(name: "dot", centre: .zero, size: .zero)
        #expect(Set(order(Models.boxes([flat, dot, cube("box", 0, 0, 0, 1)]))) == ["flat", "dot", "box"])
        #expect(order(Models.boxes([dot])) == ["dot"])
    }

    @Test func sameInputGivesSameOrder() {
        let boxes = (0..<24).map { (i: Int) -> Box in
            let x = Double(i * 7 % 11), y = Double(i * 5 % 7), z = Double(i * 3 % 5), size = 1 + Double(i % 4) / 2
            return cube("\(i)", x, y, z, size)
        }
        let doc = Models.boxes(boxes)
        let first = order(doc)
        #expect(order(doc) == first)
        #expect(Set(first).count == 24)
    }
}
