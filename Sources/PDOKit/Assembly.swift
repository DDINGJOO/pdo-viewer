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

/// A suggested building order derived from the edges the file says belong together.
/// Parts connected by such edges form a group. How groups attach to each other is not stored in a
/// PDO file, so no joins are invented for that.
public struct AssemblyPlan: Sendable {
    public struct Group: Equatable, Sendable {
        public var steps: Range<Int>
    }

    public let steps: [AssemblyStep]
    public let groups: [Group]
    public let stepOfPart: [Int?]

    public init(document: PDODocument, geometry: PatternGeometry) {
        let count = geometry.parts.count
        let joins = Self.joins(document)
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

        var steps: [AssemblyStep] = [], groups: [Group] = []
        var stepOfPart = [Int?](repeating: nil, count: count)
        for g in Self.nearestFirst(members, document: document, geometry: geometry) {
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
            groups.append(Group(steps: first..<steps.count))
        }
        (self.steps, self.groups, self.stepOfPart) = (steps, groups, stepOfPart)
    }

    /// Edges shared by two faces that the pattern does not keep together as a fold.
    private static func joins(_ document: PDODocument) -> [Join] {
        struct Key: Hashable { var object, faceLow, faceHigh, vertexLow, vertexHigh: Int }
        func key(_ o: Int, _ f1: Int, _ f2: Int, _ v1: Int, _ v2: Int) -> Key {
            Key(object: o, faceLow: min(f1, f2), faceHigh: max(f1, f2), vertexLow: min(v1, v2), vertexHigh: max(v1, v2))
        }
        var folds = Set<Key>()
        for part in document.unfolding?.parts ?? [] where document.objects.indices.contains(part.object) {
            for line in part.lines {
                guard let second = line.second else { continue }
                let corners = document.objects[part.object].faces[line.first.face].corners
                guard let i = corners.firstIndex(where: { $0.vertex == line.first.vertex }) else { continue }
                folds.insert(key(part.object, line.first.face, second.face,
                                 corners[i].vertex, corners[(i + 1) % corners.count].vertex))
            }
        }
        var result: [Join] = []
        for (o, object) in document.objects.enumerated() {
            for e in object.edges {
                guard let other = e.faceB, let a = object.faces[e.faceA].part, let b = object.faces[other].part,
                      !folds.contains(key(o, e.faceA, other, e.vertexA, e.vertexB)) else { continue }
                result.append(Join(object: o, vertexA: e.vertexA, vertexB: e.vertexB, part: a,
                                   face: e.faceA, otherPart: b, otherFace: other))
            }
        }
        return result
    }

    /// Starts with the largest group and always continues with the one closest in space.
    private static func nearestFirst(
        _ groups: [[Int]], document: PDODocument, geometry: PatternGeometry
    ) -> [Int] {
        guard !groups.isEmpty, let unfolding = document.unfolding else { return [] }
        var boxes: [(low: SIMD3<Double>, high: SIMD3<Double>)] = []
        var areas: [Double] = []
        for group in groups {
            var low = SIMD3<Double>(repeating: .infinity), high = -low
            for p in group {
                let object = document.objects[unfolding.parts[p].object]
                for shape in geometry.parts[p].faces {
                    for c in object.faces[shape.face].corners {
                        low = simd_min(low, object.vertices[c.vertex])
                        high = simd_max(high, object.vertices[c.vertex])
                    }
                }
            }
            boxes.append((low, high))
            areas.append(group.reduce(0) { $0 + geometry.parts[$1].area })
        }
        var distance = [Double](repeating: .infinity, count: groups.count)
        var left = Array(groups.indices), order: [Int] = []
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
