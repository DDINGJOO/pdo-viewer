import Foundation
import simd

/// The pattern as plain shapes in page millimetres (y down), ready for drawing and hit testing.
public struct PatternGeometry: Sendable {
    public enum SegmentKind: Sendable { case cut, mountain, valley }

    public struct Segment: Sendable {
        public var kind: SegmentKind
        public var a, b: SIMD2<Double>
        public var isHidden: Bool
        public var face: Int
        public var vertexA, vertexB: Int
    }

    public struct FaceShape: Sendable {
        public var face: Int
        public var material: Int?
        public var points: [SIMD2<Double>]
        public var uvs: [SIMD2<Double>]
    }

    public struct PartShape: Sendable {
        public var faces: [FaceShape] = []
        public var segments: [Segment] = []
        /// Four points each: edge start, outer start, outer end, edge end.
        public var flaps: [[SIMD2<Double>]] = []
        /// Bounds of everything drawn for this part.
        public var bounds = MMRect(x: 0, y: 0, width: 0, height: 0)
        public var area = 0.0
    }

    public let parts: [PartShape]

    /// An edge as seen from one of its faces.
    struct EdgeSide: Hashable {
        var face, low, high: Int
        init(_ face: Int, _ v1: Int, _ v2: Int) { (self.face, low, high) = (face, min(v1, v2), max(v1, v2)) }
    }

    public init(document: PDODocument) {
        guard let unfolding = document.unfolding else { parts = []; return }
        var shapes = [PartShape](repeating: PartShape(), count: unfolding.parts.count)
        for object in document.objects {
            for (f, face) in object.faces.enumerated() {
                guard let p = face.part, !face.corners.isEmpty else { continue }
                let origin = SIMD2(unfolding.parts[p].bounds.x, unfolding.parts[p].bounds.y)
                let points = face.corners.map { $0.position + origin }
                shapes[p].faces.append(FaceShape(
                    face: f, material: face.material, points: points, uvs: face.corners.map(\.uv)))
                shapes[p].area += abs(signedArea(points))
            }
        }
        // Face on the other side of each edge: a flap ends up on that face, so it folds the same way.
        let glued = document.objects.map { object in
            var other: [EdgeSide: Int] = [:]
            for e in object.edges {
                guard let b = e.faceB else { continue }
                other[EdgeSide(e.faceA, e.vertexA, e.vertexB)] = b
                other[EdgeSide(b, e.vertexA, e.vertexB)] = e.faceA
            }
            return other
        }
        for (p, part) in unfolding.parts.enumerated() where document.objects.indices.contains(part.object) {
            let object = document.objects[part.object], partners = glued[part.object]
            let origin = SIMD2(part.bounds.x, part.bounds.y)
            for line in part.lines {
                let face = object.faces[line.first.face]
                guard let i = face.corners.firstIndex(where: { $0.vertex == line.first.vertex }) else { continue }
                let corner = face.corners[i], next = face.corners[(i + 1) % face.corners.count]
                let a = corner.position + origin, b = next.position + origin
                var hidden = line.isHidden
                var kind = SegmentKind.cut
                if let second = line.second {
                    let bend = Self.bend(object, line.first.face, second.face, from: corner.vertex, to: next.vertex)
                    kind = line.type == 1 ? .mountain : line.type == 2 ? .valley : bend > 0 ? .valley : .mountain
                    if document.settings.hideFlatFolds, 180 - abs(bend) >= document.settings.flatFoldAngle {
                        hidden = true
                    }
                } else if document.settings.showFlaps, corner.hasFlap,
                          let flap = Self.flap(corner, a, b, clockwise: signedArea(face.corners.map(\.position)) > 0) {
                    shapes[p].flaps.append(flap)
                    let bend = partners[EdgeSide(line.first.face, corner.vertex, next.vertex)].map {
                        Self.bend(object, line.first.face, $0, from: corner.vertex, to: next.vertex)
                    } ?? 0
                    kind = line.type == 1 ? .mountain : line.type == 2 || bend > 0 ? .valley : .mountain
                }
                if line.type == 3 { hidden = true }
                shapes[p].segments.append(Segment(
                    kind: kind, a: a, b: b, isHidden: hidden, face: line.first.face,
                    vertexA: corner.vertex, vertexB: next.vertex))
            }
        }
        for p in shapes.indices {
            let all = shapes[p].faces.flatMap(\.points) + shapes[p].flaps.flatMap { $0 }
            guard let first = all.first else { continue }
            let low = all.reduce(first, simd_min), high = all.reduce(first, simd_max)
            shapes[p].bounds = MMRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
        }
        parts = shapes
    }

    /// Fold angle in degrees seen from the printed side: 0 is flat, positive folds towards the viewer.
    static func bend(_ object: Object3D, _ first: Int, _ second: Int, from v1: Int, to v2: Int) -> Double {
        func normal(_ face: Face) -> SIMD3<Double> {
            let p = face.corners.map { object.vertices[$0.vertex] }
            let sum = p.indices.reduce(SIMD3<Double>.zero) { $0 + cross(p[$1] - p[0], p[($1 + 1) % p.count] - p[0]) }
            let length = simd_length(sum)
            return length > 0 ? sum / length : .zero
        }
        let a = object.faces[first], b = object.faces[second]
        let n1 = normal(a), n2 = normal(b)
        let edge = object.vertices[v2] - object.vertices[v1]
        let length = simd_length(edge)
        guard length > 0 else { return 0 }
        let angle = atan2(simd_dot(cross(n1, n2), edge / length), simd_dot(n1, n2)) * 180 / .pi
        // Front faces run counter-clockwise. If the page shows them clockwise, we look at the back.
        let seesFront = signedArea(a.corners.map(\.position)) < 0
        return seesFront ? -angle : angle
    }

    static func flap(_ corner: Corner, _ a: SIMD2<Double>, _ b: SIMD2<Double>, clockwise: Bool) -> [SIMD2<Double>]? {
        let edge = b - a, length = simd_length(edge), h = corner.flapHeight
        guard length > 0, h > 0, h.isFinite else { return nil }
        let along = edge / length
        let out = clockwise ? SIMD2(along.y, -along.x) : SIMD2(-along.y, along.x)
        func inset(_ angle: Double) -> Double {
            let t = tan(angle)
            return t.isFinite && abs(t) > 1e-6 ? h / t : 0
        }
        let s = inset(corner.flapAngleStart), e = inset(corner.flapAngleEnd)
        // A short edge cannot hold the full height; its sides meet in a point.
        let fit = s + e > length ? length / (s + e) : 1
        return [a, a + along * (s * fit) + out * (h * fit), b - along * (e * fit) + out * (h * fit), b]
    }
}
