import simd

/// Splits pieces into compact neighbourhoods, so that building stays in one area of the model.
enum Clustering {
    /// - Parameters:
    ///   - together: pairs that must share a cluster.
    ///   - touching: pieces that meet; clusters grow along these first.
    static func neighbourhoods(
        _ centres: [SIMD3<Double>], together: [(Int, Int)], touching: [Set<Int>], typicalSize: Int = 18, maximumSize: Int = 30
    ) -> [[Int]] {
        var members: [[Int]?] = centres.indices.map { [$0] }
        var middle = centres, near = touching
        var owner = Array(centres.indices)
        var count = centres.count

        func cost(_ a: Int, _ b: Int) -> Double {
            let (n, m) = (Double(members[a]!.count), Double(members[b]!.count))
            // Ward's criterion: how much the spread inside clusters grows.
            let growth = n * m / (n + m) * simd_distance_squared(middle[a], middle[b])
            return near[a].contains(b) ? growth : growth * 4
        }
        func merge(_ a: Int, _ b: Int) {
            let (n, m) = (Double(members[a]!.count), Double(members[b]!.count))
            middle[a] = (middle[a] * n + middle[b] * m) / (n + m)
            for i in members[b]! { owner[i] = a }
            members[a]! += members[b]!
            members[b] = nil
            near[a].formUnion(near[b])
            near[a].subtract([a, b])
            for c in near[b] where c != a && members[c] != nil { near[c].remove(b); near[c].insert(a) }
            near[b] = []
            count -= 1
        }
        for (a, b) in together where owner[a] != owner[b] { merge(owner[a], owner[b]) }

        let target = max(1, Int((Double(centres.count) / Double(typicalSize)).rounded()))
        var best = [(to: Int, cost: Double)?](repeating: nil, count: centres.count)
        func search(_ a: Int) {
            best[a] = nil
            for b in members.indices where b != a && members[b] != nil
                && members[a]!.count + members[b]!.count <= maximumSize {
                let c = cost(a, b)
                if c < best[a]?.cost ?? .infinity { best[a] = (b, c) }
            }
        }
        for a in members.indices where members[a] != nil { search(a) }
        while count > target {
            guard let a = members.indices.filter({ members[$0] != nil && best[$0] != nil })
                .min(by: { (best[$0]!.cost, $0) < (best[$1]!.cost, $1) }) else { break }
            let b = best[a]!.to
            merge(a, b)
            best[b] = nil
            for c in members.indices where members[c] != nil {
                if c == a || best[c] == nil || best[c]!.to == a || best[c]!.to == b { search(c) }
                else if members[c]!.count + members[a]!.count <= maximumSize, cost(c, a) < best[c]!.cost {
                    best[c] = (a, cost(c, a))
                }
            }
        }
        return members.compactMap { $0?.sorted() }.sorted { $0[0] < $1[0] }
    }
}
