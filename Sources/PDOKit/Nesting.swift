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

    /// The rays from one piece that pass through others: ray i goes through `hits[ends[i - 1]..<ends[i]]`.
    private struct Rays {
        var ends: [Int32] = [], hits: [Int32] = []
        subscript(i: Int) -> ArraySlice<Int32> { hits[(i == 0 ? 0 : Int(ends[i - 1]))..<Int(ends[i])] }
    }
    private let blocked: [Rays]
    /// More pieces on one ray are not kept, so that stacks of thousands of sheets fit into memory.
    static let piecesPerRay = 32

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
        struct Result { var inside: [Int: Double] = [:], touching = Set<Int>(), blocked = Rays() }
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
                        if !hits.isEmpty {
                            r.blocked.hits += hits.prefix(Self.piecesPerRay)
                            r.blocked.ends.append(Int32(r.blocked.hits.count))
                        }
                    }
                    // Pieces are often open at one end, so a few free directions are allowed.
                    for (b, n) in seen where Double(n) >= 0.85 * Double(Self.directions.count) {
                        r.inside[Int(b), default: 0] += 1 / Double(Self.pointsPerPiece)
                    }
                    tree.pieces(near: p, reach, except: Int32(a), into: &hits)
                    r.touching.formUnion(hits.map(Int.init))
                }
                for t in pieces[a] { for (p, q) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] {
                    tree.pieces(near: p, reach, except: Int32(a), into: &hits)
                    r.touching.formUnion(hits.map(Int.init))
                    guard p != q else { continue }
                    tree.pieces(along: p, simd_normalize(q - p), upTo: simd_distance(p, q), except: Int32(a), into: &hits)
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

    /// Below this share of free directions a piece can hardly be put in place any more.
    static let reachable = 0.2

    /// Counts from how many directions pieces can still be reached while units are put in place one by
    /// one. A unit is a single piece or a whole neighbourhood; its pieces do not count as covering each other.
    private struct Access {
        private let unit: [Int?] // by piece, nil if it takes no part
        private var isPlaced: [Bool]
        /// For each ray from a piece the units it passes through.
        private var rays: [Rays]
        private var isOpen: [[Bool]]
        /// For each unit the rays it blocks.
        private var blocks: [[(piece: Int32, ray: Int32)]]
        /// For each unit the pieces it would cover, with the number of directions it would take away.
        private var loss: [[Int: Int]]
        private(set) var free: [Int]
        /// Directions that units not yet in place will take away.
        private(set) var threatened: [Int]

        init(_ nesting: Nesting, unit: [Int?], units: Int) {
            self.unit = unit
            isPlaced = [Bool](repeating: false, count: units)
            rays = [Rays](repeating: Rays(), count: unit.count)
            isOpen = [[Bool]](repeating: [], count: unit.count)
            blocks = [[(piece: Int32, ray: Int32)]](repeating: [], count: units)
            loss = [[Int: Int]](repeating: [:], count: units)
            free = [Int](repeating: Nesting.raysPerPiece, count: unit.count)
            threatened = [Int](repeating: 0, count: unit.count)
            for a in unit.indices where unit[a] != nil {
                var mine = Rays()
                for i in nesting.blocked[a].ends.indices {
                    let first = mine.hits.count
                    for h in nesting.blocked[a][i] {
                        guard let u = unit[Int(h)], u != unit[a], !mine.hits[first...].contains(Int32(u)) else { continue }
                        mine.hits.append(Int32(u))
                        blocks[u].append((Int32(a), Int32(mine.ends.count)))
                        loss[u][a, default: 0] += 1
                    }
                    if mine.hits.count > first { mine.ends.append(Int32(mine.hits.count)) }
                }
                isOpen[a] = [Bool](repeating: true, count: mine.ends.count)
                threatened[a] = mine.ends.count
                rays[a] = mine
            }
        }

        /// Pieces that could no longer be put in place after this unit. Those already hard to reach are
        /// listed only if it makes a real difference to them.
        func shutIn(by u: Int) -> [Int] {
            let limit = Nesting.reachable * Double(Nesting.raysPerPiece)
            return loss[u].compactMap { a, lost in
                let now = Double(free[a]), left = now - Double(lost)
                return !isPlaced[unit[a]!] && left < limit && (now >= limit || left < 0.6 * now) ? a : nil
            }
        }

        mutating func place(_ u: Int) {
            isPlaced[u] = true
            for (piece, ray) in blocks[u] {
                let a = Int(piece), i = Int(ray)
                guard isOpen[a][i], !isPlaced[unit[a]!] else { continue }
                isOpen[a][i] = false
                free[a] -= 1
                threatened[a] -= 1
                for c in rays[a][i] { loss[Int(c)][a]! -= 1 }
            }
            blocks[u] = []
        }
    }

    /// Order in which to build `members`: from the core outwards, each piece meeting one that is already
    /// there, and nothing shut in or covered before it has been put in place.
    /// - Parameter earlier: pieces that are in place before the first of the members.
    public func buildOrder(_ members: [Int], after earlier: [Int] = []) -> [Int] {
        let depth = Dictionary(uniqueKeysWithValues: fromInside(members).enumerated().map { ($1, $0) })
        var unit = [Int?](repeating: nil, count: inside.count)
        for (u, p) in members.enumerated() { unit[p] = u }
        for p in earlier { unit[p] = members.count }
        var access = Access(self, unit: unit, units: members.count + 1)
        access.place(members.count)
        var contents: [Int: [Int]] = [:] // what a piece surrounds
        for a in members {
            for (b, share) in inside[a] where share >= 0.5 && share >= inside[b][a] ?? 0 { contents[b, default: []].append(a) }
        }
        // The core meets the most pieces and is itself hidden by them. Meeting counts more, because small
        // pieces stuck onto a large one are half hidden by it.
        let present = Set(members)
        let weights = Dictionary(uniqueKeysWithValues: members.map { a -> (Int, Double) in
            let met = Double(touching[a].intersection(present).count)
            return (a, met * met * Double(access.threatened[a]))
        })
        var rest = present, next = Set<Int>(), order: [Int] = []
        while !rest.isEmpty {
            var waiting = [next.min { depth[$0]! < depth[$1]! }
                ?? rest.max { (weights[$0]!, -depth[$0]!) < (weights[$1]!, -depth[$1]!) }!]
            while let b = waiting.last {
                // Whatever has to be in place before b. Placing one piece can shut in others, so look again after each.
                let first = ((contents[b] ?? []) + access.shutIn(by: unit[b]!))
                    .filter { rest.contains($0) && !waiting.contains($0) }.min { depth[$0]! < depth[$1]! }
                if let first { waiting.append(first); continue }
                waiting.removeLast()
                access.place(unit[b]!)
                rest.remove(b)
                order.append(b)
                next.remove(b)
                next.formUnion(touching[b].intersection(rest))
            }
        }
        return order
    }

    /// Order in which to build whole neighbourhoods. The one that shuts in the fewest pieces of the others
    /// comes next. If several do equally well, it starts with the most hidden one and goes on with the nearest.
    /// - Parameter gap: distance between two neighbourhoods.
    func order(of parts: [[Int]], after earlier: [Int], areas: [Double], gap: (Int, Int) -> Double) -> [Int] {
        var unit = [Int?](repeating: nil, count: inside.count)
        for (u, pieces) in parts.enumerated() { for p in pieces { unit[p] = u } }
        for p in earlier { unit[p] = parts.count }
        var access = Access(self, unit: unit, units: parts.count + 1)
        access.place(parts.count)
        var distance = [Double](repeating: .infinity, count: parts.count)
        var left = Array(parts.indices), order: [Int] = []
        while !left.isEmpty {
            func rank(_ u: Int) -> (Int, Double, Double, Double, Int) {
                let hidden = parts[u].reduce(0) { $0 + access.threatened[$1] }
                return (access.shutIn(by: u).count, distance[u], -Double(hidden) / Double(max(1, parts[u].count)), -areas[u], u)
            }
            let next = left.map(rank).min { $0 < $1 }!.4
            access.place(next)
            order.append(next)
            left.removeAll { $0 == next }
            for u in left { distance[u] = min(distance[u], gap(next, u)) }
        }
        return order
    }

    /// Share of directions (0...1) from which each piece can be reached when its turn comes in `order`.
    func access(in order: [Int]) -> [Double] {
        var turn = [Int](repeating: .max, count: inside.count)
        for (i, p) in order.enumerated() { turn[p] = i }
        return order.map { a in
            let rays = blocked[a], shut = rays.ends.indices.count { i in rays[i].contains { turn[Int($0)] < turn[a] } }
            return 1 - Double(shut) / Double(Self.raysPerPiece)
        }
    }

    /// The pieces from the most hidden to the most exposed one, found by taking the model apart:
    /// whatever is most exposed comes off first. A covered piece never comes off before its cover.
    func fromInside(_ members: [Int]) -> [Int] {
        var covers = [Int: [(piece: Int32, ray: Int32)]](minimumCapacity: members.count) // by cover
        let present = Set(members)
        var waiting: [Int: [Int]] = [:] // piece -> covers left on each blocked ray
        var free: [Int: Int] = [:]
        for a in members {
            var left = [Int](repeating: 0, count: blocked[a].ends.count)
            for i in left.indices {
                for b in blocked[a][i] where present.contains(Int(b)) {
                    left[i] += 1
                    covers[Int(b), default: []].append((Int32(a), Int32(i)))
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
            for (p, r) in covers[next] ?? [] {
                let piece = Int(p), ray = Int(r)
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

    /// Whether a ray passes through within `length`, in either sense of the surface.
    func isHit(from o: SIMD3<Double>, _ d: SIMD3<Double>, upTo length: Double = .infinity) -> Bool {
        let e = b - a, f = c - a, p = cross(d, f), det = simd_dot(e, p)
        guard abs(det) > 1e-14 else { return false }
        let s = o - a, u = simd_dot(s, p) / det
        guard u >= 0, u <= 1 else { return false }
        let q = cross(s, e), v = simd_dot(d, q) / det, t = simd_dot(f, q) / det
        return v >= 0 && u + v <= 1 && t > 0 && t <= length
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

    func pieces(along o: SIMD3<Double>, _ d: SIMD3<Double>, upTo length: Double = .infinity, except: Int32, into found: inout [Int32]) {
        let inverse = 1 / d
        visit(&found, except: except) { low, high in
            let t1 = (low - o) * inverse, t2 = (high - o) * inverse
            let near = max(0, simd_reduce_max(simd_min(t1, t2)))
            return near <= length && simd_reduce_min(simd_max(t1, t2)) >= near
        } test: { $0.isHit(from: o, d, upTo: length) }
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
