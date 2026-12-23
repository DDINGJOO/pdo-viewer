import Foundation
import simd

/// How separately built pieces of a model hide, contain and touch each other.
///
/// A PDO file only says which edges are glued. What sits inside what is measured on the 3D model: from
/// points on every piece, rays go out in all directions, and the pieces they pass through are counted.
public struct Nesting: Sendable {
    /// `inside[a][b]`: share of piece a's surface (0...1) that is surrounded by piece b.
    public let inside: [[Int: Double]]
    /// Pieces whose surfaces meet or run through each other.
    public let touching: [Set<Int>]

    /// Every ray as the pieces it passes through, `rays[a]` belonging to piece a. Free rays are not listed.
    private let blocked: [[[Int32]]]

    static let pointsPerPiece = 48
    static let directions: [SIMD3<Double>] = (0..<26).map { i in
        // Evenly spread over the sphere.
        let z = 1 - (2 * Double(i) + 1) / 26, r = (1 - z * z).squareRoot(), t = Double(i) * .pi * (3 - 5.0.squareRoot())
        return SIMD3(r * cos(t), r * sin(t), z)
    }
    private static var raysPerPiece: Int { pointsPerPiece * directions.count }

    /// - Parameters:
    ///   - pieces: triangles of each piece.
    ///   - reach: distance up to which two surfaces count as touching.
    public init(pieces: [[Triangle]], reach: Double) {
        let tree = TriangleTree(pieces.enumerated().flatMap { i, t in t.map { (Int32(i), $0) } })
        struct Result { var inside: [Int: Double] = [:], touching = Set<Int>(), blocked: [[Int32]] = [] }
        var results = [Result](repeating: Result(), count: pieces.count)
        results.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: pieces.count) { a in
                var r = Result()
                var hits: [Int32] = []
                for p in Self.samples(pieces[a]) {
                    var seen: [Int32: Int] = [:]
                    for d in Self.directions {
                        tree.pieces(along: p, d, except: Int32(a), into: &hits)
                        for h in hits { seen[h, default: 0] += 1 }
                        if !hits.isEmpty { r.blocked.append(hits) }
                    }
                    // Pieces are often open at one end, so a few free directions are allowed.
                    for (b, n) in seen where Double(n) >= 0.85 * Double(Self.directions.count) {
                        r.inside[Int(b), default: 0] += 1 / Double(Self.pointsPerPiece)
                    }
                    tree.pieces(near: p, reach, except: Int32(a), into: &hits)
                    r.touching.formUnion(hits.map(Int.init))
                }
                for t in pieces[a] { for p in [t.a, t.b, t.c] {
                    tree.pieces(near: p, reach, except: Int32(a), into: &hits)
                    r.touching.formUnion(hits.map(Int.init))
                } }
                r.touching.formUnion(r.inside.keys)
                out[a] = r
            }
        }
        for a in results.indices { for b in results[a].touching { results[b].touching.insert(a) } }
        inside = results.map(\.inside)
        touching = results.map(\.touching)
        blocked = results.map(\.blocked)
    }

    /// Below this share of free directions a piece can no longer be put in place.
    private static let reachable = 0.2

    /// Order in which to build `members`: from the core outwards, each piece meeting one that is already
    /// there, and nothing shut in or covered before it has been put in place.
    public func buildOrder(_ members: [Int]) -> [Int] {
        let depth = Dictionary(uniqueKeysWithValues: fromInside(members).enumerated().map { ($1, $0) })
        let present = Set(members), rays = Double(Self.raysPerPiece)
        // The core meets the most pieces and is itself hidden by them. Meeting counts more, because small
        // pieces stuck onto a large one are half hidden by it.
        func weight(_ a: Int) -> Double {
            let hidden = blocked[a].count { $0.contains { present.contains(Int($0)) } }
            let met = Double(touching[a].intersection(present).count)
            return met * met * Double(hidden)
        }
        var open = blocked.indices.map { present.contains($0) ? [Bool](repeating: true, count: blocked[$0].count) : [] }
        var free = [Int: Int](uniqueKeysWithValues: members.map { ($0, Self.raysPerPiece) })
        var rest = present, order: [Int] = [], visiting = Set<Int>()

        /// Pieces that have to be in place before `b` is added.
        func needed(before b: Int) -> [Int] {
            rest.filter { a in
                guard a != b, !visiting.contains(a) else { return false }
                if let share = inside[a][b], share >= 0.5, share >= inside[b][a] ?? 0 { return true }
                let lost = blocked[a].indices.count { open[a][$0] && blocked[a][$0].contains(Int32(b)) }
                let left = Double(free[a]! - lost)
                return left < Self.reachable * rays && left < 0.6 * Double(free[a]!)
            }.sorted { depth[$0]! < depth[$1]! }
        }
        func place(_ b: Int) {
            visiting.insert(b)
            // Placing one piece can shut in others, so look again after each.
            while let first = needed(before: b).first { place(first) }
            visiting.remove(b)
            rest.remove(b)
            order.append(b)
            for a in rest {
                for i in blocked[a].indices where open[a][i] && blocked[a][i].contains(Int32(b)) {
                    open[a][i] = false
                    free[a]! -= 1
                }
            }
        }
        let weights = Dictionary(uniqueKeysWithValues: members.map { ($0, weight($0)) })
        while !rest.isEmpty {
            let next = rest.filter { !touching[$0].isDisjoint(with: order) }
            if let b = next.min(by: { depth[$0]! < depth[$1]! }) { place(b) }
            else { place(rest.max { (weights[$0]!, -depth[$0]!) < (weights[$1]!, -depth[$1]!) }!) }
        }
        return order
    }

    /// The pieces from the most hidden to the most exposed one, found by taking the model apart:
    /// whatever is most exposed comes off first. A covered piece never comes off before its cover.
    func fromInside(_ members: [Int]) -> [Int] {
        var covers = [Int: [(piece: Int, ray: Int)]](minimumCapacity: members.count) // by cover
        let present = Set(members)
        var waiting: [Int: [Int]] = [:] // piece -> covers left on each blocked ray
        var free: [Int: Int] = [:]
        for a in members {
            var left = [Int](repeating: 0, count: blocked[a].count)
            for (i, ray) in blocked[a].enumerated() {
                for b in ray where present.contains(Int(b)) {
                    left[i] += 1
                    covers[Int(b), default: []].append((a, i))
                }
            }
            free[a] = Self.raysPerPiece - left.count { $0 > 0 }
            waiting[a] = left
        }
        var remaining = members, removed: [Int] = []
        while !remaining.isEmpty {
            // On a tie the later piece in the file comes off first.
            let next = remaining.max { (free[$0]!, $0) < (free[$1]!, $1) }!
            remaining.removeAll { $0 == next }
            removed.append(next)
            for (piece, ray) in covers[next] ?? [] {
                waiting[piece]![ray] -= 1
                if waiting[piece]![ray] == 0 { free[piece]! += 1 }
            }
        }
        return removed.reversed()
    }

    /// Points spread evenly over the piece's surface; the same input always gives the same points.
    private static func samples(_ triangles: [Triangle]) -> [SIMD3<Double>] {
        var sums: [Double] = [], total = 0.0
        for t in triangles { total += t.area; sums.append(total) }
        guard total > 0, total.isFinite else { return [] }
        return (0..<pointsPerPiece).map { i in
            let at = (Double(i) + 0.5) / Double(pointsPerPiece) * total
            var low = 0, high = sums.count - 1
            while low < high { let m = (low + high) / 2; if sums[m] < at { low = m + 1 } else { high = m } }
            var u = (Double(i + 1) * 0.7548776662466927).truncatingRemainder(dividingBy: 1)
            var v = (Double(i + 1) * 0.5698402909980532).truncatingRemainder(dividingBy: 1)
            if u + v > 1 { (u, v) = (1 - u, 1 - v) }
            let t = triangles[low]
            return t.a + (t.b - t.a) * u + (t.c - t.a) * v
        }
    }
}

public struct Triangle: Sendable {
    public var a, b, c: SIMD3<Double>
    public init(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) { (self.a, self.b, self.c) = (a, b, c) }
    var area: Double { simd_length(cross(b - a, c - a)) / 2 }

    /// Whether a ray passes through, in either sense of the surface.
    func isHit(from o: SIMD3<Double>, _ d: SIMD3<Double>) -> Bool {
        let e = b - a, f = c - a, p = cross(d, f), det = simd_dot(e, p)
        guard abs(det) > 1e-14 else { return false }
        let s = o - a, u = simd_dot(s, p) / det
        guard u >= 0, u <= 1 else { return false }
        let q = cross(s, e), v = simd_dot(d, q) / det
        return v >= 0 && u + v <= 1 && simd_dot(f, q) / det > 0
    }

    func distance(to p: SIMD3<Double>) -> Double {
        // Inside the prism over the triangle the plane is closest, otherwise one of the sides.
        let n = cross(b - a, c - a), nn = simd_length_squared(n)
        if nn > 0, simd_dot(cross(b - a, p - a), n) >= 0, simd_dot(cross(c - b, p - b), n) >= 0,
           simd_dot(cross(a - c, p - c), n) >= 0 {
            return abs(simd_dot(p - a, n)) / nn.squareRoot()
        }
        func side(_ s: SIMD3<Double>, _ e: SIMD3<Double>) -> Double {
            let d = e - s, l = simd_length_squared(d)
            let t = l > 0 ? min(1, max(0, simd_dot(p - s, d) / l)) : 0
            return simd_distance(p, s + d * t)
        }
        return min(side(a, b), side(b, c), side(c, a))
    }
}

/// Bounding volume hierarchy over the triangles of all pieces.
private struct TriangleTree {
    private struct Node { var low, high: SIMD3<Double>; var first, count, right: Int32 } // count 0: inner node
    private var nodes: [Node] = []
    private var triangles: [(piece: Int32, shape: Triangle)]

    init(_ input: [(Int32, Triangle)]) {
        triangles = input.map { (piece: $0.0, shape: $0.1) }
        if !triangles.isEmpty { build(0, triangles.count) }
    }

    private mutating func build(_ from: Int, _ to: Int) {
        var low = SIMD3<Double>(repeating: .infinity), high = -low, cl = low, ch = high
        for t in triangles[from..<to] {
            for p in [t.shape.a, t.shape.b, t.shape.c] { low = simd_min(low, p); high = simd_max(high, p) }
            let c = t.shape.a + t.shape.b + t.shape.c
            cl = simd_min(cl, c); ch = simd_max(ch, c)
        }
        let me = nodes.count, size = ch - cl
        nodes.append(Node(low: low, high: high, first: Int32(from), count: Int32(to - from), right: 0))
        guard to - from > 4, simd_reduce_max(size) > 0 else { return }
        let axis = size.x >= size.y && size.x >= size.z ? 0 : size.y >= size.z ? 1 : 2
        triangles[from..<to].sort { ($0.shape.a + $0.shape.b + $0.shape.c)[axis] < ($1.shape.a + $1.shape.b + $1.shape.c)[axis] }
        let middle = (from + to) / 2
        nodes[me].count = 0
        build(from, middle)
        nodes[me].right = Int32(nodes.count)
        build(middle, to)
    }

    func pieces(along o: SIMD3<Double>, _ d: SIMD3<Double>, except: Int32, into found: inout [Int32]) {
        let inverse = 1 / d
        visit(&found, except: except) { low, high in
            let t1 = (low - o) * inverse, t2 = (high - o) * inverse
            return simd_reduce_min(simd_max(t1, t2)) >= max(0, simd_reduce_max(simd_min(t1, t2)))
        } test: { $0.isHit(from: o, d) }
    }

    func pieces(near p: SIMD3<Double>, _ reach: Double, except: Int32, into found: inout [Int32]) {
        visit(&found, except: except) { low, high in
            simd_distance(simd_clamp(p, low, high), p) <= reach
        } test: { $0.distance(to: p) <= reach }
    }

    @inline(__always)
    private func visit(_ found: inout [Int32], except: Int32, box: (SIMD3<Double>, SIMD3<Double>) -> Bool,
                       test: (Triangle) -> Bool) {
        found.removeAll(keepingCapacity: true)
        guard !nodes.isEmpty else { return }
        withUnsafeTemporaryAllocation(of: Int32.self, capacity: 128) { stack in
            stack[0] = 0
            var top = 1
            while top > 0 {
                top -= 1
                let i = stack[top], node = nodes[Int(i)]
                guard box(node.low, node.high) else { continue }
                if node.count == 0 {
                    stack[top] = i + 1; stack[top + 1] = node.right
                    top += 2
                } else {
                    for t in triangles[Int(node.first)..<Int(node.first + node.count)]
                    where t.piece != except && !found.contains(t.piece) && test(t.shape) { found.append(t.piece) }
                }
            }
        }
    }
}
