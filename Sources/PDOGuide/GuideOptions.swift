import Foundation
import PDOKit

/// What a person adds to the automatic guide, read from a JSON file. Everything is optional.
package struct GuideOptions: Codable, Equatable {
    package struct Section: Codable, Equatable {
        package var title: String
        package var note: String?
        /// Names of 3D objects whose parts belong to the section.
        package var objects: [String]?
        /// Part numbers as shown after the "#", starting at 1.
        package var parts: [Int]?
    }

    package var title: String?
    /// Which way the model faces, in degrees around the vertical axis; 0 is +z. The file does not say,
    /// so without this the guide speaks of "one side" and "the other side".
    package var frontAngle: Double?
    /// Shown on the first page.
    package var notes: [String]?
    package var sections: [Section]?
    /// What a sheet is called where the builder prints it, by sheet number, e.g. "3": "PDF p. 4".
    package var sheets: [String: String]?
    /// Where to find single parts, by part number, if that differs from the sheet they are on.
    package var places: [String: String]?
    package init() {}

    package enum Problem: Error, Equatable { case unknownObject(String), unknownPart(Int), unknownSheet(String) }

    /// Part lists for `AssemblyPlan`. Names that do not exist are an error, not silently ignored.
    package func partLists(_ document: PDODocument) throws -> [[Int]] {
        let parts = document.unfolding?.parts ?? []
        return try (sections ?? []).map { section in
            for name in section.objects ?? [] where !document.objects.contains(where: { $0.name == name }) {
                throw Problem.unknownObject(name)
            }
            for n in section.parts ?? [] where !parts.indices.contains(n - 1) { throw Problem.unknownPart(n) }
            let names = Set(section.objects ?? [])
            return (section.parts ?? []).map { $0 - 1 }
                + parts.indices.filter { document.objects.indices.contains(parts[$0].object) && names.contains(document.objects[parts[$0].object].name) }
        }
    }

    package func check(_ layout: PageLayout) throws {
        for key in (places ?? [:]).keys.sorted() where !(Int(key).map { layout.pageOfPart.indices.contains($0 - 1) } ?? false) {
            throw Problem.unknownPart(Int(key) ?? 0)
        }
        for key in (sheets ?? [:]).keys.sorted() where !(Int(key).map { layout.pages.indices.contains($0 - 1) } ?? false) {
            throw Problem.unknownSheet(key)
        }
    }
}
