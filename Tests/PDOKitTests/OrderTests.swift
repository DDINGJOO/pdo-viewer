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

    /// The six sides of a hollow cube, each made of `tiles` x `tiles` separate plates.
    private func shell(_ tiles: Int, half: Double, at centre: SIMD3<Double> = .zero) -> [Box] {
        let t = 2 * half / Double(tiles)
        return (0..<6 * tiles * tiles).map { (i: Int) -> Box in
            let axis = i % 3, u = Double(i / 6 % tiles), v = Double(i / 6 / tiles)
            var c = SIMD3<Double>.zero, s = SIMD3<Double>(repeating: t - 0.1)
            c[axis] = i % 6 < 3 ? half : -half
            s[axis] = 0.1
            c[(axis + 1) % 3] = -half + (u + 0.5) * t
            c[(axis + 2) % 3] = -half + (v + 0.5) * t
            return Box(name: "shell", centre: centre + c, size: s)
        }
    }

    /// Too many blocks for one section: the sections must follow the same rule as the blocks within one.
    @Test(arguments: [(3, 5.0), (4, 2.2)], [false, true])
    func sectionsGoFromTheInsideOut(shell size: (tiles: Int, half: Double), coreFirstInFile: Bool) {
        let core = (0..<27).map { (i: Int) -> Box in
            let x = Double(i % 3) + 6, y = Double(i / 3 % 3) - 1, z = Double(i / 9) - 1
            return cube("core", x, y, z, 1)
        }
        let cover = shell(size.tiles, half: size.half, at: SIMD3(7, 0, 0))
        let doc = Models.boxes(coreFirstInFile ? core + cover : cover + core), p = plan(doc), names = order(doc)
        #expect(p.sections.count > 2)
        #expect(names.first == "core" && names.last == "shell")
        #expect(p.groups.allSatisfy { !$0.isHardToReach })
    }

    /// No single plate shuts the ball in, but all of them together do.
    @Test func piecesAreNotShutInLittleByLittle() throws {
        let doc = Models.boxes(shell(2, half: 5) + [cube("ball", 0, 0, 0, 3)]), p = plan(doc)
        let ball = try #require(order(doc).firstIndex(of: "ball"))
        #expect(p.groups[ball].access >= 0.2)
        #expect(p.groups.allSatisfy { !$0.isHardToReach })
    }

    /// The caller's order stands, but what it makes difficult is said.
    @Test func requestedOrderThatShutsSomethingInIsReported() {
        let doc = Models.boxes(shell(1, half: 3) + [cube("ball", 0, 0, 0, 1)]), p = plan(doc, sections: [Array(0..<6), [6]])
        #expect(order(doc, sections: [Array(0..<6), [6]]).last == "ball")
        #expect(p.groups.map(\.isHardToReach) == [false, false, false, false, false, false, true])
        #expect(plan(doc).groups.allSatisfy { !$0.isHardToReach })
    }

    /// More layers than are kept for one direction.
    @Test func manyLayersAreBuiltFromTheInside() {
        let n = Nesting.piecesPerRay + 12
        let sizes: [Double] = (0..<n).map { (i: Int) -> Double in Double(i * 13 % n) + 1 }
        let boxes = sizes.map { cube("\($0)", 0, 0, 0, $0) }
        #expect(order(Models.boxes(boxes, scale: 1)) == sizes.sorted().map { "\($0)" })
    }

    /// Neither the corners of the rod nor those of the plate are near the other one.
    @Test func piecesRunningThroughEachOtherTouch() {
        let plate = Box(name: "plate", size: SIMD3(100, 100, 1))
        for (x, meets) in [(0.0, true), (90, false)] {
            let rod = Box(name: "rod", centre: SIMD3(x, 0, 0), size: SIMD3(6, 6, 120))
            for boxes in [[plate, rod], [rod, plate]] {
                #expect(plan(Models.boxes(boxes, scale: 1)).groups.allSatisfy { $0.touching.isEmpty != meets })
            }
        }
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
