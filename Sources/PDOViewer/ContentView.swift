import PDOKit
import PDORender
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject var model: ViewerModel
    let title: String

    init(pattern: LoadedPattern, title: String) {
        _model = StateObject(wrappedValue: ViewerModel(pattern))
        self.title = title
    }

    private var hasPattern: Bool { !model.pattern.layout.pages.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if !model.pattern.document.warnings.isEmpty { WarningBar(warnings: model.pattern.document.warnings) }
            HSplitView {
                ModelView(model: model).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                if hasPattern {
                    PatternView(model: model).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            if model.step != nil { AssemblyBar(model: model) } else { InfoBar(model: model) }
        }
        .frame(minWidth: 760, minHeight: 480)
        .focusedSceneValue(\.viewer, model)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $model.mode) {
                    Text("View").tag(ViewerModel.Mode.browse)
                    Text("Assembly").tag(ViewerModel.Mode.assemble)
                }
                .pickerStyle(.segmented)
                .disabled(model.steps.isEmpty)
            }
            ToolbarItemGroup {
                Button { model.exportPDF(suggestedName: title) } label: { Label("Save as PDF", systemImage: "arrow.down.doc") }
                    .help("Save the pattern as a life-size PDF")
                    .disabled(model.printablePages.isEmpty)
                Button { model.printPattern() } label: { Label("Print", systemImage: "printer") }
                    .help("Print the pattern at life size")
                    .disabled(model.printablePages.isEmpty)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                            if let error { NSAlert(error: error).runModal() }
                        }
                    }
                }
            }
            return true
        }
    }
}

private struct InfoBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        let d = model.pattern.document
        HStack(spacing: 12) {
            if let part = model.selected {
                Text("Part \(model.partName(part))").bold()
                if let page = model.pageNumber(part) { Text("Page \(page)") }
            } else {
                Text("\(d.unfolding?.parts.count ?? 0) parts, \(model.pattern.layout.pages.count) pages")
                if !d.settings.author.isEmpty { Text(d.settings.author).lineLimit(1) }
                if !d.settings.comment.isEmpty { Text(d.settings.comment).lineLimit(1).help(d.settings.comment) }
            }
            Spacer()
            if d.isEditLocked {
                Label("Editing locked by the author", systemImage: "lock")
                    .help("Viewing and assembly are not affected.")
            }
        }
        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 34)
    }
}

private struct WarningBar: View {
    let warnings: [PDOWarning]

    var body: some View {
        Label {
            Text(warnings.map(\.message).joined(separator: "  ·  ")).lineLimit(3).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.callout).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.12))
    }
}

extension PDOWarning {
    var message: String {
        switch self {
        case .noUnfolding: String(localized: "This file has no unfolded pattern, only a 3D model.")
        case .invalidFaces(let n): String(localized: "\(n) damaged faces are not shown correctly.")
        case .invalidEdges(let n): String(localized: "\(n) damaged edges were skipped, so some joints may be missing.")
        case .invalidLines(let n): String(localized: "\(n) damaged pattern lines were skipped.")
        case .unreadableTexture(let m): String(localized: "The texture of “\(m)” could not be read.")
        case .unreadableImages(let n): String(localized: "\(n) pictures on the pattern could not be read.")
        case .unreadableSettings: String(localized: "The page settings could not be read. A4 paper is assumed, so page breaks may differ.")
        case .unknownPaperType(let t): String(localized: "Unknown paper size (\(t)). A4 is assumed, so page breaks may differ.")
        case .unknownLineTypes(let n): String(localized: "\(n) lines have an unknown type and are drawn by their fold angle.")
        }
    }
}

struct AssemblyBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        if let step = model.step {
            let plan = model.pattern.plan, group = plan.groups[step.group].steps
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button { model.goToGroup(offset: -1) } label: { Image(systemName: "backward.end.fill") }
                        .help("Previous group").accessibilityLabel("Previous group")
                    Button { model.go(to: model.stepIndex - 1) } label: { Label("Back", systemImage: "chevron.left") }
                        .keyboardShortcut(.leftArrow, modifiers: []).disabled(model.stepIndex == 0)
                    Button { model.go(to: model.stepIndex + 1) } label: { Label("Next", systemImage: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: []).buttonStyle(.borderedProminent)
                        .disabled(model.stepIndex + 1 >= plan.steps.count)
                    Button { model.goToGroup(offset: 1) } label: { Image(systemName: "forward.end.fill") }
                        .help("Next group").accessibilityLabel("Next group")
                    Text("Step \(model.stepIndex + 1) of \(plan.steps.count)").bold().monospacedDigit()
                    Text("Group \(step.group + 1) of \(plan.groups.count), part \(model.stepIndex - group.lowerBound + 1) of \(group.count)")
                        .foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Toggle("Show whole model", isOn: $model.showsWholeModel)
                        .help("See where this group belongs on the finished model")
                    Label("Suggested order", systemImage: "info.circle").foregroundStyle(.secondary)
                        .help("PDO files contain no building order. This one is worked out from the edges that belong together.")
                }
                HStack(spacing: 10) {
                    Button { model.reveal(step.part) } label: {
                        Text("Part \(model.partName(step.part))").bold()
                        if let page = model.pageNumber(step.part) { Text("Page \(page)").foregroundStyle(.secondary) }
                    }
                    instructions(step, isLast: model.stepIndex == group.upperBound - 1, isOnlyGroup: plan.groups.count == 1)
                }
                .font(.callout)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func instructions(_ step: AssemblyStep, isLast: Bool, isOnlyGroup: Bool) -> some View {
        let numbered = Array(step.joins.enumerated())
        let others = Dictionary(grouping: numbered.filter { !$0.element.isSelfJoin }, by: { $0.element.otherPart })
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(others.keys.sorted(), id: \.self) { part in
                    Button { model.reveal(part) } label: {
                        HStack(spacing: 4) {
                            badges(others[part]!.map(\.offset))
                            Text("glue to \(model.partName(part))")
                            if let page = model.pageNumber(part) { Text("Page \(page)").foregroundStyle(.secondary) }
                        }
                    }
                    .buttonStyle(.plain).help("Show this part in the pattern")
                }
                let own = numbered.filter { $0.element.isSelfJoin }.map(\.offset)
                if !own.isEmpty {
                    HStack(spacing: 4) { badges(own); Text("glue the part to itself") }
                }
                if step.joins.isEmpty { Text("Cut out and fold.").foregroundStyle(.secondary) }
                if isLast && !isOnlyGroup {
                    Label("Group finished. The file does not say where it attaches; use its 3D position.", systemImage: "cube.transparent")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func badges(_ joins: [Int]) -> some View {
        HStack(spacing: 2) {
            ForEach(joins.prefix(8), id: \.self) { i in
                Text(verbatim: AssemblyMarks.label(i)).font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color(cgColor: AssemblyMarks.color(i).cgColor)))
            }
            if joins.count > 8 { Text(verbatim: "+\(joins.count - 8)").font(.caption) }
        }
    }
}

// MARK: Menu

private struct ViewerKey: FocusedValueKey { typealias Value = ViewerModel }
extension FocusedValues {
    var viewer: ViewerModel? {
        get { self[ViewerKey.self] }
        set { self[ViewerKey.self] = newValue }
    }
}

struct PrintCommand: View {
    @FocusedValue(\.viewer) private var model
    var body: some View {
        Button("Print…") { model?.printPattern() }.keyboardShortcut("p").disabled(model?.printablePages.isEmpty ?? true)
    }
}
