import Foundation
import PDOKit
import simd

/// Numbers and colours for the edges glued in one step. Both sides of a joint share them.
public enum AssemblyMarks {
    private static let palette: [RGBA] = [
        (0.86, 0.15, 0.15), (0.10, 0.42, 0.87), (0.05, 0.55, 0.28), (0.80, 0.40, 0.00),
        (0.52, 0.22, 0.78), (0.00, 0.50, 0.55), (0.80, 0.13, 0.50), (0.42, 0.34, 0.20),
    ].map { RGBA(r: $0.0, g: $0.1, b: $0.2, a: 1) }

    public static func label(_ join: Int) -> String { String(join + 1) }
    public static func color(_ join: Int) -> RGBA { palette[join % palette.count] }

    /// Marks in pattern millimetres: one on the new part and one on the part it is glued to.
    public static func pattern(_ step: AssemblyStep, geometry: PatternGeometry) -> [EdgeMark] {
        step.joins.enumerated().flatMap { i, join in
            [(join.part, join.face), (join.otherPart, join.otherFace)].compactMap { part, face in
                geometry.parts[part].segments.first {
                    $0.face == face && Set([$0.vertexA, $0.vertexB]) == Set([join.vertexA, join.vertexB])
                }.map {
                    EdgeMark(part: part, a: $0.a, b: $0.b, outward: outward($0, geometry.parts[part]), label: label(i), color: color(i))
                }
            }
        }
    }

    private static func outward(_ s: PatternGeometry.Segment, _ part: PatternGeometry.PartShape) -> SIMD2<Double> {
        guard let face = part.faces.first(where: { $0.face == s.face }), simd_distance(s.a, s.b) > 0 else { return .zero }
        // Edges run along the outline, so its turning direction tells the outside, even on concave faces.
        let along = simd_normalize(s.b - s.a)
        return signedArea(face.points) > 0 ? SIMD2(along.y, -along.x) : SIMD2(-along.y, along.x)
    }
}
