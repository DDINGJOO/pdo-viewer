import Foundation
import PDOKit
import PDORender

var paths = Array(CommandLine.arguments.dropFirst())
var pdfPath: String?
var listsSteps = false
if paths.first == "--pdf", paths.count == 3 { pdfPath = paths[1]; paths.removeFirst(2) }
if paths.first == "--steps" { listsSteps = true; paths.removeFirst() }
guard !paths.isEmpty, !paths[0].hasPrefix("-") else {
    FileHandle.standardError.write(Data("usage: pdoinfo file.pdo ...\n       pdoinfo --pdf out.pdf file.pdo\n       pdoinfo --steps file.pdo ...\n".utf8))
    exit(64)
}
var failures: Int32 = 0
for path in paths {
    let name = (path as NSString).lastPathComponent
    do {
        let start = Date()
        let doc = try PDOParser.parse(Data(contentsOf: URL(fileURLWithPath: path)))
        let geometry = PatternGeometry(document: doc)
        let layout = PageLayout(document: doc, geometry: geometry)
        let plan = AssemblyPlan(document: doc, geometry: geometry)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let segments = geometry.parts.flatMap(\.segments).filter { !$0.isHidden }
        func number(_ k: PatternGeometry.SegmentKind) -> Int { segments.filter { $0.kind == k }.count }
        print("""
            \(name): format \(doc.version) (\(doc.application.isEmpty ? "Designer 2" : doc.application), build \(doc.build))\
            \(doc.isEditLocked ? ", edit-locked" : "")
              objects \(doc.objects.count), faces \(doc.objects.reduce(0) { $0 + $1.faces.count }), \
            parts \(doc.unfolding?.parts.count ?? 0), textures \(doc.materials.filter { $0.texture != nil }.count), \
            texts \(doc.unfolding?.texts.count ?? 0)
              pages \(layout.pages.filter { !$0.isOffSheet }.count) + \(layout.pages.filter(\.isOffSheet).count) off sheet, \
            lines: cut \(number(.cut)), mountain \(number(.mountain)), valley \(number(.valley))
              assembly: \(plan.groups.count) groups, \(plan.steps.count) steps, \
            \(plan.steps.reduce(0) { $0 + $1.joins.count }) glued edges
              warnings: \(doc.warnings.isEmpty ? "none" : "\(doc.warnings)"); \(ms) ms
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
            let renderer = PatternRenderer(document: doc, geometry: geometry)
            guard let pdf = PDFExporter.data(renderer: renderer, layout: layout, pages: layout.pages) else {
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
