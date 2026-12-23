import Foundation
import PDOKit

let paths = CommandLine.arguments.dropFirst()
guard !paths.isEmpty else {
    FileHandle.standardError.write(Data("usage: pdoinfo file.pdo ...\n".utf8))
    exit(64)
}
var failures: Int32 = 0
for path in paths {
    let name = (path as NSString).lastPathComponent
    do {
        let start = Date()
        let doc = try PDOParser.parse(Data(contentsOf: URL(fileURLWithPath: path)))
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        print("""
            \(name): format \(doc.version) (\(doc.application.isEmpty ? "Designer 2" : doc.application), build \(doc.build))\
            \(doc.isEditLocked ? ", edit-locked" : "")
              objects \(doc.objects.count), faces \(doc.objects.reduce(0) { $0 + $1.faces.count }), \
            parts \(doc.unfolding?.parts.count ?? 0), textures \(doc.materials.filter { $0.texture != nil }.count), \
            texts \(doc.unfolding?.texts.count ?? 0), read in \(ms) ms
              warnings: \(doc.warnings.isEmpty ? "none" : "\(doc.warnings)")
            """)
    } catch {
        failures += 1
        print("\(name): FAILED \(error)")
    }
}
exit(failures == 0 ? 0 : 1)
