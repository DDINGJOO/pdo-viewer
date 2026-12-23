import CryptoKit
import PDFKit
import PDOKit
import PDORender
import SwiftUI

/// Everything derived from a file once, when it is opened.
final class LoadedPattern {
    let document: PDODocument
    let geometry: PatternGeometry
    let layout: PageLayout
    let plan: AssemblyPlan
    let renderer: PatternRenderer
    let repeatedNames: Set<String>
    /// Identifies the file's content, so a renamed or moved file keeps its progress.
    let id: String

    init(_ data: Data) throws {
        document = try PDOParser.parse(data)
        geometry = PatternGeometry(document: document)
        layout = PageLayout(document: document, geometry: geometry)
        plan = AssemblyPlan(document: document, geometry: geometry)
        renderer = PatternRenderer(document: document, geometry: geometry)
        let names = Dictionary(grouping: document.unfolding?.parts ?? [], by: \.name)
        repeatedNames = Set(names.filter { $0.value.count > 1 }.keys)
        id = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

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
    @Published private(set) var stepIndex: Int
    /// Show the complete model faintly to see where the current group belongs.
    @Published var showsWholeModel = UserDefaults.standard.bool(forKey: "showsWholeModel") {
        didSet { UserDefaults.standard.set(showsWholeModel, forKey: "showsWholeModel") }
    }
    /// Part the pattern view should scroll to; the counter makes repeated requests distinct.
    @Published private(set) var focusRequest: (part: Int, serial: Int)?

    private var stepKey: String { "step." + pattern.id }

    init(_ pattern: LoadedPattern) {
        self.pattern = pattern
        // Reopening a half-built model continues where the builder stopped.
        let assembling = UserDefaults.standard.bool(forKey: "assembling." + pattern.id) && !pattern.plan.steps.isEmpty
        _mode = Published(initialValue: assembling ? .assemble : .browse)
        let saved = UserDefaults.standard.integer(forKey: "step." + pattern.id)
        _stepIndex = Published(initialValue: pattern.plan.steps.indices.contains(saved) ? saved : 0)
        focus()
    }

    var steps: [AssemblyStep] { pattern.plan.steps }
    var step: AssemblyStep? { mode == .assemble && steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }
    var marks: [EdgeMark] { step.map { AssemblyMarks.pattern($0, geometry: pattern.geometry) } ?? [] }
    var printablePages: [PageLayout.Page] { pattern.layout.pages.filter { !$0.isOffSheet } }

    func go(to index: Int) {
        guard steps.indices.contains(index), index != stepIndex else { return }
        stepIndex = index
        UserDefaults.standard.set(index, forKey: stepKey)
        focus()
    }

    func goToGroup(offset: Int) {
        guard let step else { return }
        let groups = pattern.plan.groups
        // "Previous" first returns to the start of the current group.
        if offset < 0, stepIndex > groups[step.group].steps.lowerBound {
            go(to: groups[step.group].steps.lowerBound)
        } else if groups.indices.contains(step.group + offset) {
            go(to: groups[step.group + offset].steps.lowerBound)
        }
    }

    /// A click in either view. While assembling it jumps to the step that adds the part.
    func pick(_ part: Int?, scroll: Bool) {
        if mode == .assemble {
            if let part, let s = pattern.plan.stepOfPart[part] { go(to: s) }
        } else {
            selected = part
            if scroll, let part { reveal(part) }
        }
    }

    func reveal(_ part: Int) { focusRequest = (part, (focusRequest?.serial ?? 0) + 1) }

    private func focus() { if let step { reveal(step.part) } }

    func partName(_ part: Int) -> String {
        let name = pattern.document.unfolding?.parts[part].name ?? ""
        if name.isEmpty { return "#\(part + 1)" }
        // Many patterns reuse names, which would read as "glue A to A".
        return pattern.repeatedNames.contains(name) ? "\(name) #\(part + 1)" : name
    }

    func pageNumber(_ part: Int) -> Int? { pattern.layout.pageOfPart[part].map { $0 + 1 } }

    // MARK: Paper

    private func pdf() -> Data? {
        PDFExporter.data(renderer: pattern.renderer, layout: pattern.layout, pages: printablePages)
    }

    func exportPDF(suggestedName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedName + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let data = pdf() else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url)
        } catch { NSAlert(error: error).runModal() }
    }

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
