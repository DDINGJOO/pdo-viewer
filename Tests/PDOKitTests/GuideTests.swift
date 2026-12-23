import Foundation
import Metal
import PDFKit
import Testing
import simd
@testable import PDOGuide
@testable import PDOKit

private typealias Box = Models.Box
private let nested = Models.boxes([
    Box(name: "outer", size: SIMD3(repeating: 4)), Box(name: "inner", size: SIMD3(repeating: 1)),
    Box(name: "knob", centre: SIMD3(2.5, 0, 0), size: SIMD3(repeating: 1)),
])

private func manual(_ doc: PDODocument, _ options: GuideOptions = GuideOptions(), korean: Bool = true) throws -> PDFDocument {
    let pattern = try LoadedPattern(doc, id: "test", sections: options.partLists)
    let data = try GuideExporter(pattern, title: "모형", options: options, text: GuideText(korean: korean)).data()
    return try #require(PDFDocument(data: data))
}

private func bookmarks(_ pdf: PDFDocument) -> [String] {
    guard let root = pdf.outlineRoot else { return [] }
    return (0..<root.numberOfChildren).compactMap { root.child(at: $0)?.label }
}

/// The text of the row for one block. PDFKit breaks lines differently, so spaces are removed.
private func flat(_ s: String?) -> String { (s ?? "").filter { !$0.isWhitespace } }

@Suite struct WordingTests {
    private func lines(_ doc: PDODocument) -> [[String]] {
        let plan = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc)), text = GuideText(korean: true)
        return plan.groups.indices.map { text.surroundings(of: $0, in: plan).map { ($0.isImportant ? "! " : "") + $0.line } }
    }

    @Test func innerPieceAndItsCoverPointAtEachOther() {
        #expect(lines(nested) == [
            ["2번 안으로 들어갑니다."],
            ["! 먼저 만든 1번이 이 안에 들어갑니다. 닫기 전에 넣으세요."],
            ["이미 만든 2번과 맞닿습니다."],
        ])
    }

    @Test func pieceThatHardlyGoesInAnyMoreIsPointedOut() {
        let doc = Models.boxes([Box(size: SIMD3(repeating: 4)), Box()])
        let plan = AssemblyPlan(document: doc, geometry: PatternGeometry(document: doc), sections: [[0], [1]])
        let said = GuideText(korean: false).surroundings(of: 1, in: plan)
        #expect(said.contains { $0.isImportant && $0.line.contains("Almost surrounded") })
        #expect(!GuideText(korean: false).surroundings(of: 0, in: plan).contains { $0.line.contains("Almost surrounded") })
    }

    @Test func separatePiecesHaveNothingToSay() {
        #expect(lines(Models.boxes([Box(), Box(centre: SIMD3(9, 0, 0))])) == [[], []])
    }

    @Test func everyGapIsExplained() {
        for korean in [true, false] {
            let text = GuideText(korean: korean)
            #expect(text.warnings([]) == [])
            for w in [PDOWarning.partsOffSheet(3), .partsWithoutSheet(3), .facesWithoutPart(3), .unresolvedEdges(3)] {
                #expect(text.warnings([w]).count == 1 && text.warnings([w])[0].contains("3"))
            }
            #expect(text.warnings([.invalidFaces(1), .invalidEdges(2)]).count == 1)
        }
    }
}

@Suite struct OptionTests {
    @Test func partsAndObjectsBecomePartLists() throws {
        let json = #"{"sections":[{"title":"A","objects":["knob"]},{"title":"B","parts":[2],"objects":["outer"]}],"frontAngle":90}"#
        let o = try JSONDecoder().decode(GuideOptions.self, from: Data(json.utf8))
        #expect(try o.partLists(nested) == [[2], [1, 0]])
        #expect(o.frontAngle == 90)
    }

    /// A misspelt name must not quietly move parts to another section.
    @Test func unknownNamesAreErrors() throws {
        var o = GuideOptions()
        o.sections = [.init(title: "A", objects: ["Knob"])]
        #expect(throws: GuideOptions.Problem.unknownObject("Knob")) { try o.partLists(nested) }
        o.sections = [.init(title: "A", parts: [4])]
        #expect(throws: GuideOptions.Problem.unknownPart(4)) { try o.partLists(nested) }
        let layout = PageLayout(document: nested, geometry: PatternGeometry(document: nested))
        o.sheets = ["9": "x"]
        #expect(throws: GuideOptions.Problem.unknownSheet("9")) { try o.check(layout) }
        (o.sheets, o.places) = (nil, ["0": "x"])
        #expect(throws: GuideOptions.Problem.unknownPart(0)) { try o.check(layout) }
        (o.sheets, o.places) = (["1": "x"], ["3": "y"])
        try o.check(layout)
    }
}

@Suite struct PositionTests {
    @Test func lookingAroundKeepsThePlace() {
        var p = BuildPosition(reached: 4, of: 10)
        p.advance(by: 1)
        #expect((p.shown, p.reached) == (5, 5))
        p.look(at: 9)
        p.advance(by: -1)
        #expect((p.shown, p.reached, p.isLookingAround) == (8, 5, true))
        p.look(at: 5)
        #expect(!p.isLookingAround)
        p.look(at: 2)
        p.continueFromHere()
        p.advance(by: 1)
        #expect((p.shown, p.reached) == (3, 3))
    }

    @Test func staysInsideThePlan() {
        var p = BuildPosition(reached: 99, of: 3)
        #expect((p.shown, p.reached) == (0, 0))
        p.advance(by: -1)
        p.look(at: 3)
        #expect((p.shown, p.reached) == (0, 0))
        p.look(at: 2)
        p.continueFromHere()
        p.advance(by: 1)
        #expect(p.reached == 2)
        var empty = BuildPosition(reached: 0, of: 0)
        empty.advance(by: 1)
        #expect(empty.shown == 0)
    }
}

@Suite struct HighlightTests {
    @Test func differsFromTheModel() {
        func best(_ r: Float, _ g: Float, _ b: Float) -> Highlight {
            var m = Models.paper
            m.color3D = RGBA(r: r, g: g, b: b, a: 1)
            return Highlight.best(for: Models.boxes([Box()], materials: [m]))
        }
        #expect(best(1, 1, 1) == .orange)
        #expect(best(1, 0.7, 0.1) != .orange)
        #expect(best(0.5, 0.9, 0.3) == .orange)
    }
}

@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil), .serialized) struct ManualTests {
    @Test func everyBlockIsThereFromTheInsideOut() throws {
        let pdf = try manual(nested), text = flat(pdf.string)
        #expect(bookmarks(pdf) == ["전체 순서", "1. 묶음 1  (1–3번)", "도면 지도"])
        #expect(text.contains("먼저만든1번이이안에들어갑니다.닫기전에넣으세요."))
        #expect(text.contains("inner") == false) // parts without a name are numbered
        for part in ["#1", "#2", "#3"] { #expect(text.contains(part)) }
        #expect(text.contains("도면1쪽"))
        #expect(pdf.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842))
    }

    @Test func optionsAppearInThePrint() throws {
        var o = GuideOptions()
        o.title = "제목"
        o.notes = ["알림 하나"]
        o.sections = [.init(title: "손잡이", note: "먼저 읽기", objects: ["knob"])]
        o.sheets = ["1": "도안집 7쪽"]
        o.places = ["3": "봉투 안"]
        let pdf = try manual(nested, o), text = flat(pdf.string)
        #expect(bookmarks(pdf) == ["전체 순서", "1. 손잡이  (1번)", "2. 묶음 2  (2–3번)", "도면 지도"])
        for s in ["제목", "알림하나", "먼저읽기", "도안집7쪽", "봉투안"] { #expect(text.contains(s), "\(s)") }
    }

    /// The box may be closed long before its last part, so its first part has to tell.
    @Test func whatGoesInsideIsSaidBeforeTheBoxIsClosed() throws {
        let doc = Models.boxes([Box(size: SIMD3(repeating: 4), isSplit: true), Box()])
        let text = flat(try manual(doc).string), said = text.ranges(of: "먼저만든1번이이안에들어갑니다.닫기전에넣으세요.")
        #expect(said.count == 2) // and once more at the end
        #expect(try #require(said.first).upperBound < #require(text.firstRange(of: "6조각중2번째")).lowerBound)
        #expect(try #require(said.last).lowerBound > #require(text.firstRange(of: "6조각중6번째")).lowerBound)
    }

    /// Lines of text in the left column of a page, in page coordinates from the bottom.
    private func column(_ page: PDFPage) -> [CGRect] {
        page.selection(for: CGRect(x: 36, y: 0, width: 126, height: 800))?.selectionsByLine().map { $0.bounds(for: page) } ?? []
    }

    /// The last part is a strip along the ends of all the others, so it is glued to every one of them.
    @Test(arguments: [7, 11, 19, 51]) func manyInstructionsStayInTheirRow(neighbours: Int) throws {
        let row = String((0..<neighbours).map { Character(UnicodeScalar(UInt8(66 + $0))) })
        let doc = Models.sheet([String](repeating: row, count: neighbours + 1) + [String(repeating: "A", count: neighbours)])
        let pdf = try manual(doc, korean: false)
        for i in 1..<neighbours { #expect(flat(pdf.string).contains("\(i):gluetopart1-")) }
        for n in 0..<pdf.pageCount {
            let lines = column(pdf.page(at: n)!)
            #expect(lines.allSatisfy { $0.minY > 28 }, "page \(n + 1)")
            for i in lines.indices { for j in lines.indices where j > i {
                #expect(!lines[i].insetBy(dx: 1, dy: 2).intersects(lines[j].insetBy(dx: 1, dy: 2)), "page \(n + 1)")
            } }
        }
    }

    /// Nothing a builder has to know may fall off the first page.
    @Test func longCoverGoesOnOnTheNextPage() throws {
        var o = GuideOptions(), doc = nested
        o.title = [String](repeating: "A very long title", count: 14).joined(separator: " ")
        o.notes = (1...30).map { "Note \($0): let the glue dry before going on, or the piece will come apart in your hands again." }
        doc.unfolding!.parts[2].bounds.x = -900
        let pdf = try manual(doc, o, korean: false)
        #expect(flat(pdf.string).contains("Partsplacedoffthepaper,whicharenotprinted:1."))
        #expect(flat(pdf.string).contains("Note30:"))
        for n in 0..<2 {
            let page = pdf.page(at: n)!, lines = page.selection(for: CGRect(x: 0, y: -500, width: 595, height: 1500))!.selectionsByLine().map { $0.bounds(for: page) }
            #expect(lines.allSatisfy { $0.minY > 8 && $0.maxY < 842 }, "page \(n + 1)")
            for i in lines.indices { for j in lines.indices where j > i {
                #expect(!lines[i].insetBy(dx: 1, dy: 2).intersects(lines[j].insetBy(dx: 1, dy: 2)), "page \(n + 1)")
            } }
        }
    }

    /// Drawn pictures would hide the text below them, or the text the pictures.
    @Test(arguments: [40, 160, 400, 900]) func longSectionNoteLeavesRoomForThePictures(words: Int) throws {
        var o = GuideOptions()
        o.sections = [.init(title: "A", note: (1...words).map { "word\($0)" }.joined(separator: " "), objects: ["outer", "inner", "knob"])]
        let pdf = try manual(nested, o, korean: false)
        let pages = (0..<pdf.pageCount).map { pdf.page(at: $0)! }
        let first = try #require(pages.firstIndex { flat($0.string).contains("word1word2") })
        let last = try #require(pages.firstIndex { flat($0.string).contains("word\(words)") })
        #expect(first == last)
        let note = pages[first].selection(for: CGRect(x: 0, y: 26, width: 595, height: 770))!.selectionsByLine()
            .filter { flat($0.string).contains("word") }.map { $0.bounds(for: pages[first]) }
        #expect(note.allSatisfy { $0.minY > 30 })
        // The pulled-apart picture and its caption come below the note or on the next page.
        let caption = try #require(pages.firstIndex { flat($0.string).contains("Pulledapart.") })
        let line = try #require(pages[caption].selection(for: pages[caption].bounds(for: .mediaBox))!.selectionsByLine().first { flat($0.string).contains("Pulledapart.") }).bounds(for: pages[caption])
        #expect(caption == first ? line.maxY <= note.map(\.minY).min()! + 2 && line.minY > 500 : caption == first + 1)
    }

    @Test func unprintedPartsAreAnnounced() throws {
        var doc = nested
        doc.unfolding!.parts[2].bounds.x = -900
        let text = flat(try manual(doc, korean: false).string)
        #expect(text.contains("Partsplacedoffthepaper,whicharenotprinted:1."))
        #expect(text.contains("(notprinted)"))
    }

    /// Someone holding the second sheet must find the number of a part that begins on the first one.
    @Test func partsAcrossSheetsAreOnBothMaps() throws {
        var doc = nested
        doc.unfolding!.parts[1].bounds.x = 160 // the inner box is 50 mm wide, the sheet 180
        let pdf = try manual(doc), map = flat(pdf.page(at: pdf.pageCount - 1)!.string)
        #expect(flat(pdf.string).contains("도면1쪽,도면2쪽"))
        #expect(map.contains("도면2쪽"))
        #expect(map.filter { $0 == "1" }.count >= 3) // sheet 1, and block 1 on both sheets
    }

    @Test func canBeStopped() throws {
        let guide = try GuideExporter(try LoadedPattern(nested, id: "test"), title: "x", text: GuideText(korean: false))
        var steps = 0
        #expect(throws: CancellationError.self) {
            try guide.data { p in
                steps += 1
                #expect(p > 0 && p <= 1)
                if steps == 2 { throw CancellationError() }
            }
        }
        #expect(steps == 2)
    }

    @Test func patternWithoutPartsIsRefused() throws {
        var doc = nested
        doc.unfolding = nil
        let pattern = try LoadedPattern(doc, id: "test")
        #expect(throws: GuideExporter.Failure.nothingToBuild) { try GuideExporter(pattern, title: "x", text: GuideText(korean: false)) }
    }
}
