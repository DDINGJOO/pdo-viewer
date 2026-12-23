import Foundation
import simd

/// One edge that has to be glued.
public struct Join: Equatable, Sendable {
    public var object: Int
    public var vertexA, vertexB: Int
    /// The part being added in the step.
    public var part: Int
    public var face: Int
    /// The part it is glued to. Equal to `part` when the part closes on itself.
    public var otherPart: Int
    public var otherFace: Int
    public var isSelfJoin: Bool { part == otherPart }
}

public struct AssemblyStep: Equatable, Sendable {
    public var part: Int
    public var group: Int
    /// Edges glued in this step. The label shown for a join is its position plus one.
    public var joins: [Join]
}

/// A suggested building order. A PDO file contains none, so this one is worked out:
/// - Parts connected by glued edges form a group.
/// - Groups close to each other form a section, built one after the other.
/// - Within a section, groups inside or behind others come first (see `Nesting`).
///
/// How groups attach to each other is not stored in the file. `Group.sitsIn` and `Group.touching`
/// are measured on the 3D model and say nothing about how the joint is made.
public struct AssemblyPlan: Sendable {
    public struct Group: Equatable, Sendable {
        public var steps: Range<Int>
        public var section: Int
        /// Groups surrounding this one, with the share of its surface (0...1) that they surround.
        public var sitsIn: [Int: Double]
        /// Groups whose surface meets this one, in building order.
        public var touching: [Int]
    }

    public struct Section: Equatable, Sendable {
        public var groups: Range<Int>
        /// Position in the sections given by the caller, `nil` if this one was found automatically.
        public var requested: Int?
    }

    public let steps: [AssemblyStep]
    public let groups: [Group]
    public let sections: [Section]
    public let stepOfPart: [Int?]
    /// Edges inside one part that the pattern neither folds nor cuts, because its lines are damaged.
    /// They are left out, since "glue here" could be wrong.
    public let unresolvedEdges: Int

    /// - Parameter sections: parts of each section in the wanted order. A group belongs to the section
    ///   listing most of its parts. Groups with no listed part are divided automatically and come last.
    public init(document: PDODocument, geometry: PatternGeometry, sections requested: [[Int]] = []) {
        let count = geometry.parts.count
        let (joins, unresolved) = Self.joins(document)
        unresolvedEdges = unresolved
        var links = [[Int: Int]](repeating: [:], count: count) // part -> neighbour -> shared edges
        var joinsOfPart = [[Int]](repeating: [], count: count)
        for (i, j) in joins.enumerated() {
            joinsOfPart[j.part].append(i)
            guard !j.isSelfJoin else { continue }
            joinsOfPart[j.otherPart].append(i)
            links[j.part][j.otherPart, default: 0] += 1
            links[j.otherPart][j.part, default: 0] += 1
        }

        // Connected parts, in file order. Parts without faces have nothing to build.
        let buildable = geometry.parts.map { !$0.faces.isEmpty }
        var seen = [Bool](repeating: false, count: count)
        var members: [[Int]] = []
        for start in 0..<count where buildable[start] && !seen[start] {
            var stack = [start], found: [Int] = []
            seen[start] = true
            while let p = stack.popLast() {
                found.append(p)
                for n in links[p].keys where !seen[n] { seen[n] = true; stack.append(n) }
            }
            members.append(found.sorted())
        }

        let pieces = members.map { Self.triangles($0, document: document, geometry: geometry) }
        let scale = document.unfolding?.scale ?? 1
        let nesting = Nesting(pieces: pieces, reach: scale > 0 ? 0.5 / scale : 0) // half a millimetre on paper
        let areas = members.map { $0.reduce(0) { $0 + geometry.parts[$1].area } }
        let divided = Self.divide(members, pieces: pieces, areas: areas, nesting: nesting, requested: requested)
        let order = divided.flatMap { nesting.buildOrder($0.members) }
        var position = [Int](repeating: 0, count: members.count)
        for (i, g) in order.enumerated() { position[g] = i }
        var sections: [Section] = []
        for d in divided {
            let first = sections.last?.groups.upperBound ?? 0
            sections.append(Section(groups: first..<first + d.members.count, requested: d.requested))
        }

        var steps: [AssemblyStep] = [], groups: [Group] = []
        var stepOfPart = [Int?](repeating: nil, count: count)
        for g in order {
            let first = steps.count
            var waiting = Set(members[g])
            var shared: [Int: Int] = [:] // waiting part -> edges shared with placed parts
            func larger(_ a: Int, _ b: Int) -> Bool {
                (geometry.parts[a].area, -a) > (geometry.parts[b].area, -b)
            }
            while !waiting.isEmpty {
                let next = shared.isEmpty
                    ? waiting.min(by: larger)!
                    : shared.min { $0.value != $1.value ? $0.value > $1.value : larger($0.key, $1.key) }!.key
                waiting.remove(next)
                shared[next] = nil
                for (n, edges) in links[next] where waiting.contains(n) { shared[n, default: 0] += edges }
                stepOfPart[next] = steps.count
                let glued = joinsOfPart[next].compactMap { i -> Join? in
                    let j = joins[i]
                    if j.isSelfJoin { return j }
                    let other = j.part == next ? j.otherPart : j.part
                    guard stepOfPart[other] != nil else { return nil }
                    return j.part == next ? j : Join(
                        object: j.object, vertexA: j.vertexA, vertexB: j.vertexB, part: next,
                        face: j.otherFace, otherPart: other, otherFace: j.face)
                }
                // Joins to other parts first, then the edges that close the part itself.
                steps.append(AssemblyStep(part: next, group: groups.count,
                                          joins: glued.filter { !$0.isSelfJoin } + glued.filter(\.isSelfJoin)))
            }
            groups.append(Group(
                steps: first..<steps.count, section: sections.firstIndex { $0.groups.contains(groups.count) }!,
                sitsIn: Dictionary(uniqueKeysWithValues: nesting.inside[g].map { (position[$0.key], $0.value) }),
                touching: nesting.touching[g].map { position[$0] }.sorted()))
        }
        (self.steps, self.groups, self.sections, self.stepOfPart) = (steps, groups, sections, stepOfPart)
    }

    /// Edges shared by two faces that the pattern does not keep together as a fold.
    private static func joins(_ document: PDODocument) -> ([Join], unresolved: Int) {
        struct Key: Hashable { var object, faceLow, faceHigh, vertexLow, vertexHigh: Int }
        func key(_ o: Int, _ f1: Int, _ f2: Int, _ v1: Int, _ v2: Int) -> Key {
            Key(object: o, faceLow: min(f1, f2), faceHigh: max(f1, f2), vertexLow: min(v1, v2), vertexHigh: max(v1, v2))
        }
        struct Side: Hashable { var object: Int, edge: PatternGeometry.EdgeSide }
        var folds = Set<Key>(), cuts = Set<Side>()
        for part in document.unfolding?.parts ?? [] where document.objects.indices.contains(part.object) {
            for line in part.lines {
                let corners = document.objects[part.object].faces[line.first.face].corners
                guard let i = corners.firstIndex(where: { $0.vertex == line.first.vertex }) else { continue }
                let v1 = corners[i].vertex, v2 = corners[(i + 1) % corners.count].vertex
                if let second = line.second { folds.insert(key(part.object, line.first.face, second.face, v1, v2)) }
                else { cuts.insert(Side(object: part.object, edge: .init(line.first.face, v1, v2))) }
            }
        }
        var result: [Join] = [], unresolved = 0
        for (o, object) in document.objects.enumerated() {
            for e in object.edges {
                guard let other = e.faceB, let a = object.faces[e.faceA].part, let b = object.faces[other].part,
                      !folds.contains(key(o, e.faceA, other, e.vertexA, e.vertexB)) else { continue }
                if a == b, ![e.faceA, other].allSatisfy({ cuts.contains(Side(object: o, edge: .init($0, e.vertexA, e.vertexB))) }) {
                    unresolved += 1
                    continue
                }
                result.append(Join(object: o, vertexA: e.vertexA, vertexB: e.vertexB, part: a,
                                   face: e.faceA, otherPart: b, otherFace: other))
            }
        }
        return (result, unresolved)
    }

    /// Surface of a group in model units.
    private static func triangles(_ parts: [Int], document: PDODocument, geometry: PatternGeometry) -> [Triangle] {
        parts.flatMap { p in
            let object = document.objects[document.unfolding!.parts[p].object]
            return geometry.parts[p].faces.flatMap { shape in
                let c = object.faces[shape.face].corners.map { object.vertices[$0.vertex] }
                return triangulate(shape.points).map { Triangle(c[$0.0], c[$0.1], c[$0.2]) }
            }
        }
    }

    private static func divide(
        _ members: [[Int]], pieces: [[Triangle]], areas: [Double], nesting: Nesting, requested: [[Int]]
    ) -> [(members: [Int], requested: Int?)] {
        var wanted: [Int: Int] = [:]
        for (s, parts) in requested.enumerated() { for p in parts where wanted[p] == nil { wanted[p] = s } }
        var given = [[Int]](repeating: [], count: requested.count), rest: [Int] = []
        for (g, parts) in members.enumerated() {
            let votes = Dictionary(grouping: parts.compactMap { wanted[$0] }, by: { $0 }).mapValues(\.count)
            if let s = votes.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key { given[s].append(g) } else { rest.append(g) }
        }
        func box(_ groups: [Int]) -> (low: SIMD3<Double>, high: SIMD3<Double>) {
            var low = SIMD3<Double>(repeating: .infinity), high = -low
            for g in groups { for t in pieces[g] { for p in [t.a, t.b, t.c] { low = simd_min(low, p); high = simd_max(high, p) } } }
            return low.x <= high.x ? (low, high) : (.zero, .zero)
        }
        let place = Dictionary(uniqueKeysWithValues: rest.enumerated().map { ($1, $0) })
        let clusters = Clustering.neighbourhoods(
            rest.map { let b = box([$0]); return (b.low + b.high) / 2 },
            together: rest.flatMap { a in
                nesting.inside[a].filter { $0.value >= 0.5 }.keys.sorted().compactMap { b in place[b].map { (place[a]!, $0) } }
            },
            touching: rest.map { Set(nesting.touching[$0].compactMap { place[$0] }) }
        ).map { $0.map { rest[$0] } }
        let sorted = nearestFirst(clusters.map(box), areas: clusters.map { $0.reduce(0) { $0 + areas[$1] } })
        return given.enumerated().filter { !$0.element.isEmpty }.map { ($0.element, $0.offset) }
            + sorted.map { (clusters[$0], nil) }
    }

    /// Starts with the largest and always continues with the one closest in space to those before.
    private static func nearestFirst(_ boxes: [(low: SIMD3<Double>, high: SIMD3<Double>)], areas: [Double]) -> [Int] {
        guard !boxes.isEmpty else { return [] }
        var distance = [Double](repeating: .infinity, count: boxes.count)
        var left = Array(boxes.indices), order: [Int] = []
        var current = left.max { areas[$0] < areas[$1] }!
        while true {
            order.append(current)
            left.removeAll { $0 == current }
            guard !left.isEmpty else { return order }
            for g in left {
                let gap = simd_max(simd_max(boxes[g].low - boxes[current].high,
                                            boxes[current].low - boxes[g].high), .zero)
                distance[g] = min(distance[g], simd_length(gap))
            }
            current = left.min { (distance[$0], -areas[$0], $0) < (distance[$1], -areas[$1], $1) }!
        }
    }
}
