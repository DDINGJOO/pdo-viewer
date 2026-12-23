import PDFKit
import PDOGuide
import PDOKit
import PDORender
import SwiftUI

@MainActor
final class ViewerModel: ObservableObject {
    enum Mode: Hashable { case browse, assemble }

    let pattern: LoadedPattern
    @Published var mode: Mode {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode == .assemble, forKey: "assembling." + pattern.id)
            focus()
        }
    }
    @Published var selected: Int?
    @Published var hidesWarnings = false
    @Published private(set) var position: BuildPosition {
        didSet {
            if position.shown != oldValue.shown { focus() }
            if position.reached != oldValue.reached {
                UserDefaults.standard.set(steps[position.reached].part, forKey: Self.reachedKey(pattern))
            }
        }
    }
    var stepIndex: Int { position.shown }
    /// Show the complete model faintly to see where the current group belongs.
    @Published var showsWholeModel = UserDefaults.standard.bool(forKey: "showsWholeModel") {
        didSet { UserDefaults.standard.set(showsWholeModel, forKey: "showsWholeModel") }
    }
    /// Part the pattern view should scroll to; the counter makes repeated requests distinct.
    @Published private(set) var focusRequest: (part: Int, serial: Int)?

    /// What the buttons and menu entries for the two views do.
    enum ViewAction: Equatable { case zoom(Double), fit, turnAround }
    static let zoomStep = 1.3
    @Published private(set) var modelAction: (kind: ViewAction, serial: Int)?
    @Published private(set) var patternAction: (kind: ViewAction, serial: Int)?
    /// Whether the model was last looked at from the other side. Files do not say where the front is, so
    /// this is remembered once somebody has found it.
    private(set) var isTurned: Bool

    enum Manual: Equatable { case writing(Double), saved(URL) }
    @Published private(set) var manual: Manual?
    private var manualWork: Task<Data, Error>?

    // The part is stored, not the step, because a later version of the app may suggest another order.
    private static func reachedKey(_ pattern: LoadedPattern) -> String { "reachedPart." + pattern.id }

    init(_ pattern: LoadedPattern) {
        self.pattern = pattern
        // Reopening a half-built model continues where the builder stopped.
        let assembling = UserDefaults.standard.bool(forKey: "assembling." + pattern.id) && !pattern.plan.steps.isEmpty
        _mode = Published(initialValue: assembling ? .assemble : .browse)
        isTurned = UserDefaults.standard.bool(forKey: "turned." + pattern.id)
        let part = UserDefaults.standard.object(forKey: Self.reachedKey(pattern)) as? Int
        let reached = part.flatMap { pattern.plan.stepOfPart.indices.contains($0) ? pattern.plan.stepOfPart[$0] : nil } ?? 0
        _position = Published(initialValue: BuildPosition(reached: reached, of: pattern.plan.steps.count))
        focus()
    }

    var steps: [AssemblyStep] { pattern.plan.steps }
    var step: AssemblyStep? { mode == .assemble && steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }
    var marks: [EdgeMark] { step.map { AssemblyMarks.pattern($0, geometry: pattern.geometry) } ?? [] }
    var printablePages: [PageLayout.Page] { pattern.layout.pages.filter { !$0.isOffSheet } }

    func look(at index: Int) { position.look(at: index) }
    func advance(by offset: Int) { position.advance(by: offset) }
    func continueFromHere() { position.continueFromHere() }

    func goToGroup(offset: Int) {
        guard let step else { return }
        let groups = pattern.plan.groups
        // "Previous" first returns to the start of the current group.
        if offset < 0, stepIndex > groups[step.group].steps.lowerBound {
            look(at: groups[step.group].steps.lowerBound)
        } else if groups.indices.contains(step.group + offset) {
            look(at: groups[step.group + offset].steps.lowerBound)
        }
    }

    /// A click in either view. While assembling it shows the step that adds the part.
    func pick(_ part: Int?, scroll: Bool) {
        if mode == .assemble {
            if let part, let s = pattern.plan.stepOfPart[part] { look(at: s) }
        } else {
            selected = part
            if scroll, let part { reveal(part) }
        }
    }

    func onModel(_ action: ViewAction) {
        modelAction = (action, (modelAction?.serial ?? 0) + 1)
        guard action == .turnAround else { return }
        isTurned.toggle()
        UserDefaults.standard.set(isTurned, forKey: "turned." + pattern.id)
    }
    func onPattern(_ action: ViewAction) { patternAction = (action, (patternAction?.serial ?? 0) + 1) }

    /// Parts that are drawn beside the paper.
    var unprinted: [Int] {
        pattern.layout.pageOfPart.indices.filter { pattern.layout.pageOfPart[$0] != nil && !pattern.isPrinted($0) }
    }
    /// Shows the next one with every call.
    func revealUnprinted() {
        let parts = unprinted
        guard !parts.isEmpty else { return }
        let part = parts.first { $0 > lastUnprinted } ?? parts[0]
        lastUnprinted = part
        if mode == .browse { selected = part }
        reveal(part)
    }
    private var lastUnprinted = -1

    func reveal(_ part: Int) { focusRequest = (part, (focusRequest?.serial ?? 0) + 1) }

    private func focus() { if let step { reveal(step.part) } }

    func partName(_ part: Int) -> String { pattern.partName(part) }
    func pageList(_ part: Int) -> String { pattern.pageNumbers(part).map(String.init).joined(separator: ", ") }

    /// How the group on screen sits among the others.
    var surroundings: [(line: String, isImportant: Bool)] {
        step.map { Self.wording.surroundings(of: $0.group, in: pattern.plan) } ?? []
    }
    private static let wording = GuideText(korean: Bundle.main.preferredLocalizations.first == "ko")

    // MARK: Paper

    private func pdf() -> Data? {
        PDFExporter.data(renderer: pattern.renderer, layout: pattern.layout, pages: printablePages)
    }

    func exportPDF(suggestedName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedName + ".pdf"
        let missing = steps.count { !pattern.isPrinted($0.part) }
        if missing > 0 { panel.message = String(localized: "\(missing) parts lie outside the paper and will not be in the PDF.") }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let data = pdf() else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url)
        } catch { NSAlert(error: error).runModal() }
    }

    func exportManual(suggestedName: String) {
        guard manualWork == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = String(localized: "\(suggestedName) assembly manual") + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await writeManual(title: suggestedName, to: url) } catch { NSAlert(error: error).runModal() }
        }
    }

    /// Writes the step-by-step manual. Takes seconds to a minute, so it runs beside the window.
    /// Cancelling is not an error and leaves an existing file as it was.
    func writeManual(title: String, to url: URL) async throws {
        guard manualWork == nil else { return }
        let (pattern, text) = (pattern, Self.wording)
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            try GuideExporter(pattern, title: title, text: text).data { done in
                try Task.checkCancellation()
                Task { @MainActor in if case .writing = self?.manual { self?.manual = .writing(done) } }
            }
        }
        (manualWork, manual) = (work, .writing(0))
        defer { manualWork = nil }
        do {
            let data = try await work.value
            guard !work.isCancelled else { manual = nil; return }
            try data.write(to: url, options: .atomic)
            manual = .saved(url)
        } catch {
            manual = nil
            if !(error is CancellationError) { throw error }
        }
    }

    func cancelManual() { manualWork?.cancel() }
    var isWritingManual: Bool { if case .writing = manual { true } else { false } }
    func dismissManual() { if case .saved = manual { manual = nil } }

    func printPattern() {
        guard let data = pdf(), let document = PDFDocument(data: data) else { NSSound.beep(); return }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: pattern.layout.paperWidth * pointsPerMillimetre,
                                height: pattern.layout.paperHeight * pointsPerMillimetre)
        info.orientation = pattern.layout.paperWidth > pattern.layout.paperHeight ? .landscape : .portrait
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (0, 0, 0, 0)
        // Never scale to fit: parts must come out life size.
        document.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false)?.run()
    }
}
