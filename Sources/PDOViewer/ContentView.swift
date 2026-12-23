import PDOGuide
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
            if !model.pattern.warnings.isEmpty, !model.hidesWarnings { WarningBar(model: model) }
            HSplitView {
                ModelView(model: model).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) { ViewButtons(canTurn: true, perform: model.onModel) }
                if hasPattern {
                    PatternView(model: model).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) { ViewButtons(canTurn: false, perform: model.onPattern) }
                }
            }
            Divider()
            if let manual = model.manual { ManualBar(model: model, manual: manual); Divider() }
            if model.step != nil { AssemblyBar(model: model) } else { InfoBar(model: model) }
        }
        .frame(minWidth: 760, minHeight: 480)
        .focusedSceneValue(\.viewer, ViewerFocus(model: model, title: title))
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
                Group {
                    Button { model.exportPDF(suggestedName: title) } label: { Label("Save as PDF", systemImage: "arrow.down.doc") }
                        .help("Save the pattern as a life-size PDF")
                        .disabled(model.printablePages.isEmpty)
                    Button { model.exportManual(suggestedName: title) } label: { Label("Save assembly manual", systemImage: "book") }
                        .help("Save a step-by-step assembly manual as PDF")
                        .disabled(model.steps.isEmpty || model.isWritingManual)
                    Button { model.printPattern() } label: { Label("Print", systemImage: "printer") }
                        .help("Print the pattern at life size")
                        .disabled(model.printablePages.isEmpty)
                }
                .labelStyle(.titleAndIcon)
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
                PageLabel(model: model, part: part)
            } else {
                Text("Parts: \(d.unfolding?.parts.count ?? 0), pages: \(model.pattern.layout.pages.count)")
                if !d.settings.author.isEmpty { Text(d.settings.author).lineLimit(1) }
                if !d.settings.comment.isEmpty {
                    Text(d.settings.comment.split(whereSeparator: \.isNewline).joined(separator: "  ·  ")).lineLimit(1).help(d.settings.comment)
                }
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

/// The sheets a part is on. Parts beside the paper are easily missed, because they are never printed.
private struct PageLabel: View {
    let model: ViewerModel
    let part: Int

    var body: some View {
        if model.pageList(part).isEmpty {
            Text("Not on any page").foregroundStyle(.red)
        } else if !model.pattern.isPrinted(part) {
            Text("Page \(model.pageList(part)), not printed").foregroundStyle(.red)
        } else {
            Text("Page \(model.pageList(part))").foregroundStyle(.secondary)
        }
    }
}

private struct ManualBar: View {
    let model: ViewerModel
    let manual: ViewerModel.Manual

    var body: some View {
        HStack(spacing: 10) {
            switch manual {
            case .writing(let done):
                Text("Writing the assembly manual…")
                ProgressView(value: min(1, done)).frame(maxWidth: 240)
                Button("Cancel") { model.cancelManual() }
            case .saved(let url):
                Label("Assembly manual saved.", systemImage: "checkmark.circle.fill")
                Button("Open") { NSWorkspace.shared.open(url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Close") { model.dismissManual() }
            }
            Spacer()
        }
        .font(.callout).padding(.horizontal, 12).padding(.vertical, 6)
    }
}

/// Zooming without a trackpad or a shortcut.
private struct ViewButtons: View {
    let canTurn: Bool
    let perform: (ViewerModel.ViewAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if canTurn { button("Other side", "arrow.triangle.2.circlepath", .turnAround) }
            button("Fit into the window", "arrow.up.left.and.down.right.magnifyingglass", .fit)
            button("Zoom Out", "minus.magnifyingglass", .zoom(1 / ViewerModel.zoomStep))
            button("Zoom In", "plus.magnifyingglass", .zoom(ViewerModel.zoomStep))
        }
        .buttonStyle(.borderless).padding(.horizontal, 8).padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7)).padding(8)
    }

    private func button(_ name: LocalizedStringKey, _ symbol: String, _ action: ViewerModel.ViewAction) -> some View {
        Button { perform(action) } label: { Label(name, systemImage: symbol).labelStyle(.iconOnly) }.help(name)
    }
}

private struct WarningBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label {
                Text(model.pattern.warnings.map(\.message).joined(separator: "  ·  ")).lineLimit(3).textSelection(.enabled)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if !model.unprinted.isEmpty {
                Button("Show them") { model.revealUnprinted() }.help("Goes through the parts outside the paper one by one")
            }
            Spacer(minLength: 0)
            Button { model.hidesWarnings = true } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                .help("Hide this message until the file is opened again").accessibilityLabel("Hide this message until the file is opened again")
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
        case .unknownLineStyles(let n): String(localized: "\(n) line styles are unknown, so those lines may look different from the original.")
        case .guessedTextEncoding: String(localized: "The file does not say which language its texts use, so names may look wrong.")
        case .partsOffSheet(let n): String(localized: "\(n) parts lie outside the paper and are not printed.")
        case .partsWithoutSheet(let n): String(localized: "\(n) parts have a damaged position and are missing from the pattern.")
        case .facesWithoutPart(let n): String(localized: "\(n) faces of the 3D model are not in the pattern.")
        case .unresolvedEdges(let n): String(localized: "\(n) edges have no number, because the file does not say whether to fold or glue them.")
        }
    }
}

struct AssemblyBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        if let step = model.step {
            let plan = model.pattern.plan, group = plan.groups[step.group].steps
            VStack(alignment: .leading, spacing: 8) {
                if model.position.isLookingAround {
                    HStack(spacing: 10) {
                        Text("You are looking at another part. Your place is kept at step \(model.position.reached + 1).")
                        Button("Return to step \(model.position.reached + 1)") { model.look(at: model.position.reached) }
                        Button("Continue from here") { model.continueFromHere() }
                    }
                    .font(.callout)
                }
                HStack(spacing: 10) {
                    Button { model.goToGroup(offset: -1) } label: { Image(systemName: "backward.end.fill") }
                        .help("Previous group").accessibilityLabel("Previous group").disabled(model.stepIndex == 0)
                    Button { model.advance(by: -1) } label: { Label("Back", systemImage: "chevron.left") }
                        .keyboardShortcut(.leftArrow, modifiers: []).help("Previous step (← key)").disabled(model.stepIndex == 0)
                    Button { model.advance(by: 1) } label: { Label("Next", systemImage: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: []).buttonStyle(.borderedProminent).help("Next step (→ key)")
                        .disabled(model.stepIndex + 1 >= plan.steps.count)
                    Button { model.goToGroup(offset: 1) } label: { Image(systemName: "forward.end.fill") }
                        .help("Next group").accessibilityLabel("Next group").disabled(step.group + 1 >= plan.groups.count)
                    Text("Step \(model.stepIndex + 1) of \(plan.steps.count)").bold().monospacedDigit()
                    Text("Group \(step.group + 1) of \(plan.groups.count), part \(model.stepIndex - group.lowerBound + 1) of \(group.count)")
                        .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    Spacer()
                    Toggle("Show whole model", isOn: $model.showsWholeModel).fixedSize()
                        .help("See where this group belongs on the finished model")
                    ViewThatFits(in: .horizontal) {
                        Label("Suggested order", systemImage: "info.circle").lineLimit(1).fixedSize()
                        Image(systemName: "info.circle").accessibilityLabel("Suggested order")
                    }
                    .foregroundStyle(.secondary)
                        .help("PDO files contain no building order. This one goes from the inside to the outside, measured on the 3D model.")
                }
                HStack(spacing: 10) {
                    Button { model.reveal(step.part) } label: {
                        Text("Part \(model.partName(step.part))").bold()
                        PageLabel(model: model, part: step.part)
                    }
                    instructions(step)
                }
                .font(.callout)
                if plan.groups.count > 1 { surroundings }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var surroundings: some View {
        let lines = model.surroundings
        Label {
            if lines.isEmpty {
                Text("The file does not say where this group attaches. Use its 3D position.")
            } else {
                lines.reduce(Text(verbatim: "")) { text, l in
                    text + (l.isImportant ? Text(verbatim: l.line + "  ").bold().foregroundColor(.red) : Text(verbatim: l.line + "  "))
                }
                .help(lines.map(\.line).joined(separator: "\n"))
            }
        } icon: { Image(systemName: "cube.transparent") }
        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
    }

    @ViewBuilder
    private func instructions(_ step: AssemblyStep) -> some View {
        let numbered = Array(step.joins.enumerated())
        let others = Dictionary(grouping: numbered.filter { !$0.element.isSelfJoin }, by: { $0.element.otherPart })
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(others.keys.sorted(), id: \.self) { part in
                    Button { model.reveal(part) } label: {
                        HStack(spacing: 4) {
                            badges(others[part]!.map(\.offset))
                            Text("glue to \(model.partName(part))")
                            PageLabel(model: model, part: part)
                        }
                    }
                    .buttonStyle(.plain).help("Show this part in the pattern")
                }
                let own = numbered.filter { $0.element.isSelfJoin }.map(\.offset)
                if !own.isEmpty {
                    HStack(spacing: 4) { badges(own); Text("glue the part to itself") }
                }
                if step.joins.isEmpty { Text("Cut out and fold.").foregroundStyle(.secondary) }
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

struct ViewerFocus { let model: ViewerModel, title: String }
private struct ViewerKey: FocusedValueKey { typealias Value = ViewerFocus }
extension FocusedValues {
    var viewer: ViewerFocus? {
        get { self[ViewerKey.self] }
        set { self[ViewerKey.self] = newValue }
    }
}

struct PaperCommands: View {
    @FocusedValue(\.viewer) private var focus
    var body: some View {
        Button("Save Pattern as PDF…") { focus.map { $0.model.exportPDF(suggestedName: $0.title) } }
            .disabled(focus?.model.printablePages.isEmpty ?? true)
        Button("Save Assembly Manual…") { focus.map { $0.model.exportManual(suggestedName: $0.title) } }
            .disabled(focus?.model.steps.isEmpty ?? true)
        Divider()
        Button("Print…") { focus?.model.printPattern() }.keyboardShortcut("p").disabled(focus?.model.printablePages.isEmpty ?? true)
    }
}

struct ViewCommands: View {
    @FocusedValue(\.viewer) private var focus
    var body: some View {
        Group {
            Button("Zoom In") { focus?.model.onPattern(.zoom(ViewerModel.zoomStep)) }.keyboardShortcut("+")
            Button("Zoom Out") { focus?.model.onPattern(.zoom(1 / ViewerModel.zoomStep)) }.keyboardShortcut("-")
            Button("Fit Page into the Window") { focus?.model.onPattern(.fit) }.keyboardShortcut("0")
            Divider()
            Button("Turn the Model Around") { focus?.model.onModel(.turnAround) }
            Button("Fit Model into the Window") { focus?.model.onModel(.fit) }
        }
        .disabled(focus == nil)
        Divider()
    }
}
