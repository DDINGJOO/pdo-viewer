import simd

/// Splits a simple polygon into triangles by ear clipping. Works for concave faces.
public func triangulate(_ points: [SIMD2<Double>]) -> [(Int, Int, Int)] {
    guard points.count >= 3 else { return [] }
    if points.count == 3 { return [(0, 1, 2)] }
    func cross(_ a: Int, _ b: Int, _ c: Int) -> Double {
        let u = points[b] - points[a], v = points[c] - points[a]
        return u.x * v.y - u.y * v.x
    }
    let sign: Double = signedArea(points) < 0 ? -1 : 1
    var rest = Array(points.indices), result: [(Int, Int, Int)] = []
    while rest.count > 3 {
        let n = rest.count
        let ear = rest.indices.first { i in
            let a = rest[(i + n - 1) % n], b = rest[i], c = rest[(i + 1) % n]
            guard cross(a, b, c) * sign > 0 else { return false }
            return !rest.contains { p in
                p != a && p != b && p != c && points[p] != points[a] && points[p] != points[b]
                    && points[p] != points[c] && cross(a, b, p) * sign >= 0
                    && cross(b, c, p) * sign >= 0 && cross(c, a, p) * sign >= 0
            }
        } ?? 0 // Degenerate outline: keep going so the face still gets covered.
        result.append((rest[(ear + n - 1) % n], rest[ear], rest[(ear + 1) % n]))
        rest.remove(at: ear)
    }
    result.append((rest[0], rest[1], rest[2]))
    return result
}

/// Positive when the points run clockwise on a y-down page.
public func signedArea(_ points: [SIMD2<Double>]) -> Double {
    points.indices.reduce(0) { sum, i in
        let a = points[i], b = points[(i + 1) % points.count]
        return sum + (a.x * b.y - b.x * a.y) / 2
    }
}
