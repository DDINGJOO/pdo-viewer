import AppKit
import PDOKit
import simd

/// Colours for "this is what you are building now".
enum Highlight: CaseIterable {
    case orange, green, pink, turquoise

    var color: NSColor {
        let c = rgb
        return NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1)
    }

    private var rgb: SIMD3<Double> {
        switch self {
        case .orange: SIMD3(1, 0.72, 0.2)
        case .green: SIMD3(0.45, 0.88, 0.35)
        case .pink: SIMD3(1, 0.45, 0.8)
        case .turquoise: SIMD3(0.2, 0.88, 0.85)
        }
    }

    /// The first colour that is clearly unlike everything on the model, else the most different one.
    static func best(for document: PDODocument) -> Highlight {
        let used = Set(document.objects.flatMap { $0.faces.compactMap(\.material) }).sorted().compactMap { m -> SIMD3<Double>? in
            let c = document.materials[m]
            return c.texture == nil ? SIMD3(Double(c.color3D.r), Double(c.color3D.g), Double(c.color3D.b)) : nil
        }
        func gap(_ h: Highlight) -> Double { used.map { simd_distance($0, h.rgb) }.min() ?? .infinity }
        return allCases.first { gap($0) > 0.5 } ?? allCases.max { gap($0) < gap($1) }!
    }
}
