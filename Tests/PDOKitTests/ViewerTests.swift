import Foundation
import Metal
import PDFKit
import Testing
@testable import PDOGuide
@testable import PDOKit
@testable import PDOViewer

@MainActor @Suite struct ViewerTests {
    /// Three parts in a row; the identifier keeps the saved progress of the tests apart.
    private func pattern(_ id: String = UUID().uuidString) throws -> LoadedPattern {
        try LoadedPattern(Models.sheet(["AAABBC"]), id: id)
    }

    @Test func progressSurvivesReopeningButNotLookingAround() throws {
        let p = try pattern(), first = ViewerModel(p)
        first.mode = .assemble
        first.advance(by: 1)
        first.pick(0, scroll: false) // a click on another part
        #expect((first.stepIndex, first.position.reached) == (0, 1))
        let second = ViewerModel(p)
        #expect(second.mode == .assemble)
        #expect((second.stepIndex, second.step?.part) == (1, 1))
        second.look(at: 2)
        second.continueFromHere()
        #expect(ViewerModel(p).stepIndex == 2)
        #expect(ViewerModel(try pattern()).stepIndex == 0)
    }

    /// The part is what counts: another version of the app may put it at another step.
    @Test func progressFollowsThePartNotTheStep() throws {
        let id = UUID().uuidString, first = ViewerModel(try pattern(id))
        first.mode = .assemble
        first.look(at: 2)
        first.continueFromHere()
        let part = try #require(first.step?.part)
        let turned = Models.sheet(["ABCCCC"]) // now C is the largest and comes first
        let second = ViewerModel(try LoadedPattern(turned, id: id))
        #expect(second.step?.part == part)
        #expect(second.stepIndex == 0)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func manualIsWritten() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ViewerModel(try pattern())
        try await model.writeManual(title: "x", to: url)
        #expect(model.manual == .saved(url))
        try await model.writeManual(title: "x", to: url) // more than once per window
        #expect(PDFDocument(url: url)!.pageCount > 3)
        model.dismissManual()
        #expect(model.manual == nil)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func cancelledManualLeavesTheOldFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old".utf8).write(to: url)
        let model = ViewerModel(try LoadedPattern(Models.sheet([String](repeating: "ABCDEFGHIJKLMNOPQRSTUVWXYZ", count: 3)), id: "x"))
        let work = Task { try await model.writeManual(title: "x", to: url) }
        while model.manual == nil { await Task.yield() }
        model.cancelManual()
        try await work.value
        #expect(model.manual == nil)
        #expect(try Data(contentsOf: url) == Data("old".utf8))
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func failingToSaveIsAnError() async throws {
        let model = ViewerModel(try pattern())
        await #expect(throws: (any Error).self) { try await model.writeManual(title: "x", to: URL(fileURLWithPath: "/nowhere/x.pdf")) }
        #expect(model.manual == nil)
    }
}
