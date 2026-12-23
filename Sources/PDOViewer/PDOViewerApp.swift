import PDOGuide
import PDOKit
import PDORender
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist.
    static let pdo = UTType(importedAs: "jp.co.tamasoft.pepakura.pdo")
}

@main
struct PDOViewerApp: App {
    var body: some Scene {
        DocumentGroup(viewing: PDOFile.self) { file in
            ContentView(pattern: file.document.pattern, title: file.fileURL?.deletingPathExtension().lastPathComponent ?? "PDO")
        }
        .commands {
            CommandGroup(replacing: .printItem) { PaperCommands() }
            CommandGroup(before: .toolbar) { ViewCommands() }
        }
    }
}

struct PDOFile: FileDocument {
    static let readableContentTypes: [UTType] = [.pdo]
    static let writableContentTypes: [UTType] = []

    let pattern: LoadedPattern

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw OpenError(PDOError.notPDO) }
        do { pattern = try LoadedPattern(data) } catch { throw OpenError(error) }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        throw CocoaError(.fileWriteNoPermission) // viewer only
    }
}

struct OpenError: LocalizedError {
    let cause: Error
    init(_ cause: Error) { self.cause = cause }

    var errorDescription: String? {
        switch cause as? PDOError {
        case .notPDO:
            return String(localized: "This is not a Pepakura pattern (.pdo).")
        case .unsupportedVersion(let v):
            return String(localized: "This pattern uses format version \(v), which is not supported yet.")
        case .corrupt(let offset, let reason):
            return String(localized: "The file is damaged at byte \(offset) (\(reason)).")
        case nil:
            return cause.localizedDescription
        }
    }
}
