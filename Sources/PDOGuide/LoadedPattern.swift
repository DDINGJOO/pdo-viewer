import CryptoKit
import Foundation
import PDOKit
import PDORender

/// Everything derived from a file once, when it is opened.
package final class LoadedPattern: Sendable {
    package let document: PDODocument
    package let geometry: PatternGeometry
    package let layout: PageLayout
    package let plan: AssemblyPlan
    package let renderer: PatternRenderer
    /// Everything a builder should know is missing or uncertain.
    package let warnings: [PDOWarning]
    /// Identifies the file's content, so a renamed or moved file keeps its progress.
    package let id: String
    private let repeatedNames: Set<String>

    /// - Parameter sections: turns the document into the part lists that divide the building order.
    package convenience init(_ data: Data, sections: (PDODocument) throws -> [[Int]] = { _ in [] }) throws {
        let id = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
        try self.init(PDOParser.parse(data), id: id, sections: sections)
    }

    init(_ document: PDODocument, id: String, sections: (PDODocument) throws -> [[Int]] = { _ in [] }) throws {
        (self.document, self.id) = (document, id)
        geometry = PatternGeometry(document: document)
        layout = PageLayout(document: document, geometry: geometry)
        plan = AssemblyPlan(document: document, geometry: geometry, sections: try sections(document))
        renderer = PatternRenderer(document: document, geometry: geometry)
        warnings = document.warnings + document.gaps(geometry: geometry, layout: layout, plan: plan)
        let names = Dictionary(grouping: document.unfolding?.parts ?? [], by: \.name)
        repeatedNames = Set(names.filter { $0.value.count > 1 }.keys)
    }

    package func partName(_ part: Int) -> String {
        let name = document.unfolding?.parts[part].name ?? ""
        if name.isEmpty { return "#\(part + 1)" }
        // Many patterns reuse names, which would read as "glue A to A".
        return repeatedNames.contains(name) ? "\(name) #\(part + 1)" : name
    }

    /// Numbers of all sheets the part is on, the main one first.
    package func pageNumbers(_ part: Int) -> [Int] {
        guard let main = layout.pageOfPart[part] else { return [] }
        return [main + 1] + layout.pagesOfPart[part].filter { $0 != main }.map { $0 + 1 }
    }

    package func isPrinted(_ part: Int) -> Bool {
        layout.pageOfPart[part].map { !layout.pages[$0].isOffSheet } ?? false
    }
}
