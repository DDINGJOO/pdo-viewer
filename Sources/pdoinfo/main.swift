import Foundation
import PDOGuide
import PDOKit
import PDORender

var paths = Array(CommandLine.arguments.dropFirst())
var pdfPath: String?
var listsSteps = false
// pdoinfo --guide out.pdf [--options guide.json] [--korean] file.pdo
if paths.first == "--guide" {
    do {
        var arguments = Array(paths.dropFirst()), options = GuideOptions(), korean = false
        if let i = arguments.firstIndex(of: "--korean") { korean = true; arguments.remove(at: i) }
        if let i = arguments.firstIndex(of: "--options"), i + 1 < arguments.count {
            options = try JSONDecoder().decode(GuideOptions.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[i + 1])))
            arguments.removeSubrange(i...i + 1)
        }
        guard arguments.count == 2 else { throw CocoaError(.fileNoSuchFile) }
        let file = URL(fileURLWithPath: arguments[1])
        let pattern = try LoadedPattern(Data(contentsOf: file), sections: options.partLists)
        let guide = try GuideExporter(pattern, title: file.deletingPathExtension().lastPathComponent, options: options, text: GuideText(korean: korean))
        try guide.data().write(to: URL(fileURLWithPath: arguments[0]))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
}
if paths.first == "--pdf", paths.count == 3 { pdfPath = paths[1]; paths.removeFirst(2) }
if paths.first == "--steps" { listsSteps = true; paths.removeFirst() }
guard !paths.isEmpty, !paths[0].hasPrefix("-") else {
    FileHandle.standardError.write(Data("usage: pdoinfo file.pdo ...\n       pdoinfo --pdf out.pdf file.pdo\n       pdoinfo --steps file.pdo ...\n       pdoinfo --guide out.pdf [--options guide.json] [--korean] file.pdo\n".utf8))
    exit(64)
}
var failures: Int32 = 0
for path in paths {
    let name = (path as NSString).lastPathComponent
    do {
        let start = Date()
        let pattern = try LoadedPattern(Data(contentsOf: URL(fileURLWithPath: path)))
        let (doc, geometry, layout, plan) = (pattern.document, pattern.geometry, pattern.layout, pattern.plan)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let segments = geometry.parts.flatMap(\.segments).filter { !$0.isHidden }
        func number(_ k: PatternGeometry.SegmentKind) -> Int { segments.filter { $0.kind == k }.count }
        print("""
            \(name): format \(doc.version) (\(doc.application.isEmpty ? "unknown program" : doc.application), build \(doc.build))\
            \(doc.isEditLocked ? ", edit-locked" : "")
              objects \(doc.objects.count), faces \(doc.objects.reduce(0) { $0 + $1.faces.count }), \
            parts \(doc.unfolding?.parts.count ?? 0), textures \(doc.materials.filter { $0.texture != nil }.count), \
            texts \(doc.unfolding?.texts.count ?? 0)
              pages \(layout.pages.filter { !$0.isOffSheet }.count) + \(layout.pages.filter(\.isOffSheet).count) off sheet, \
            lines: cut \(number(.cut)), mountain \(number(.mountain)), valley \(number(.valley))
              assembly: \(plan.sections.count) sections, \(plan.groups.count) groups, \(plan.steps.count) steps, \
            \(plan.steps.reduce(0) { $0 + $1.joins.count }) glued edges
              warnings: \(pattern.warnings.isEmpty ? "none" : "\(pattern.warnings)"); \(ms) ms
            """)
        if listsSteps {
            for (i, step) in plan.steps.enumerated() {
                func label(_ p: Int) -> String { "\(doc.unfolding!.parts[p].name)#\(p + 1)" }
                let others = Set(step.joins.filter { !$0.isSelfJoin }.map(\.otherPart)).sorted().map(label)
                print("  step \(i + 1), group \(step.group + 1): \(label(step.part)), \(step.joins.count) edges",
                      others.isEmpty ? "" : "to " + others.joined(separator: ", "))
            }
        }
        if let pdfPath {
            guard let pdf = PDFExporter.data(renderer: pattern.renderer, layout: layout, pages: layout.pages) else {
                print("  nothing to export"); failures += 1; continue
            }
            try pdf.write(to: URL(fileURLWithPath: pdfPath))
        }
    } catch {
        failures += 1
        print("\(name): FAILED \(error)")
    }
}
exit(failures == 0 ? 0 : 1)
