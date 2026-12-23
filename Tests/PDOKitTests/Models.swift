import Foundation
import simd
@testable import PDOKit

/// Documents built directly, for rules that do not depend on the file format.
enum Models {
    static let paper = Material(name: "paper", color3D: RGBA(r: 1, g: 1, b: 1, a: 1), color2D: RGBA(r: 1, g: 1, b: 1, a: 1), texture: nil)

    static func document(_ objects: [Object3D], _ parts: [Part], scale: Double = 10, materials: [Material] = [paper]) -> PDODocument {
        PDODocument(version: 6, build: 0, application: "", isEditLocked: false, objects: objects, materials: materials,
                    unfolding: Unfolding(scale: scale, bounds: MMRect(x: 0, y: 0, width: 0, height: 0), parts: parts,
                                         texts: [], imagesAbove: [], imagesBelow: []),
                    settings: PageSettings(), warnings: [])
    }

    static func corner(_ vertex: Int, _ position: SIMD2<Double>) -> Corner {
        Corner(vertex: vertex, position: position, uv: .zero, hasFlap: false, flapHeight: 0, flapAngleStart: 0, flapAngleEnd: 0)
    }

    /// A flat sheet of unit squares. Every letter is a part, "." is empty. Squares of the same part are
    /// folded together, all others are glued. Letters are parts 0, 1, 2 ...
    static func sheet(_ rows: [String]) -> PDODocument {
        let cells = rows.map(Array.init), w = cells.map(\.count).max()! + 1
        var faces: [Face] = [], faceAt: [SIMD2<Int>: Int] = [:], sides: [[Int]: [Int]] = [:]
        for (y, row) in cells.enumerated() {
            for (x, c) in row.enumerated() where c != "." {
                let v = [y * w + x, y * w + x + 1, (y + 1) * w + x + 1, (y + 1) * w + x]
                faceAt[SIMD2(x, y)] = faces.count
                for i in 0..<4 { sides[[v[i], v[(i + 1) % 4]].sorted(), default: []].append(faces.count) }
                let p = [SIMD2(0.0, 0.0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)].map { ($0 + SIMD2(Double(x), Double(y))) * 10 }
                faces.append(Face(material: 0, part: Int(c.asciiValue! - 65), corners: zip(v, p).map { corner($0, $1) }))
            }
        }
        var lines = [[PatternLine]](repeating: [], count: faces.compactMap(\.part).max()! + 1)
        var edges: [Edge] = []
        for (v, f) in sides.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
            func end(_ face: Int) -> PatternLine.End {
                let c = faces[face].corners.map(\.vertex)
                return .init(face: face, vertex: c.first { v.contains($0) && v.contains(c[(c.firstIndex(of: $0)! + 1) % 4]) }!)
            }
            edges.append(Edge(faceA: f[0], faceB: f.count > 1 ? f[1] : nil, vertexA: v[0], vertexB: v[1]))
            if f.count > 1, faces[f[0]].part == faces[f[1]].part {
                lines[faces[f[0]].part!].append(PatternLine(isHidden: false, type: 0, first: end(f[0]), second: end(f[1])))
            } else {
                for face in f { lines[faces[face].part!].append(PatternLine(isHidden: false, type: 0, first: end(face), second: nil)) }
            }
        }
        let vertices = (0..<w * (rows.count + 1)).map { SIMD3(Double($0 % w), Double($0 / w), 0) }
        return document([Object3D(name: "sheet", isVisible: true, vertices: vertices, faces: faces, edges: edges)],
                        lines.enumerated().map { Part(object: 0, bounds: MMRect(x: 0, y: 0, width: 0, height: 0), name: "P\($0)", lines: $1) })
    }

    struct Box {
        var name = "", centre = SIMD3<Double>.zero, size = SIMD3<Double>(repeating: 1)
        /// Leaves out the face towards +y.
        var isOpen = false
        /// Makes every face a part of its own, all glued to each other.
        var isSplit = false
    }

    /// Boxes that are not connected by any edge. Every box is one object and, unless split, one part.
    static func boxes(_ boxes: [Box], scale: Double = 10, materials: [Material] = [paper], turned: simd_quatd? = nil) -> PDODocument {
        var objects: [Object3D] = [], parts: [Part] = []
        for (n, b) in boxes.enumerated() {
            let vertices = (0..<8).map { i -> SIMD3<Double> in
                let v = b.centre + b.size / 2 * SIMD3(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1)
                return turned?.act(v) ?? v
            }
            let quads = [[0, 1, 3, 2], [5, 4, 6, 7], [4, 0, 2, 6], [1, 5, 7, 3], [4, 5, 1, 0]] + (b.isOpen ? [] : [[2, 3, 7, 6]])
            var x = 0.0, lines: [[PatternLine]] = [[]], sides: [[Int]: [Int]] = [:]
            let faces = quads.enumerated().map { f, q -> Face in
                let w = simd_distance(vertices[q[0]], vertices[q[1]]) * scale, h = simd_distance(vertices[q[1]], vertices[q[2]]) * scale
                let p = [SIMD2(x, 0), SIMD2(x + w, 0), SIMD2(x + w, h), SIMD2(x, h)]
                x += w
                if b.isSplit, f > 0 { lines.append([]) }
                for i in 0..<4 {
                    lines[lines.count - 1].append(PatternLine(isHidden: false, type: 0, first: .init(face: f, vertex: q[i]), second: nil))
                    sides[[q[i], q[(i + 1) % 4]].sorted(), default: []].append(f)
                }
                return Face(material: n % materials.count, part: parts.count + lines.count - 1, corners: zip(q, p).map { corner($0, $1) })
            }
            let edges = sides.sorted { $0.key.lexicographicallyPrecedes($1.key) }
                .map { Edge(faceA: $1[0], faceB: $1.count > 1 ? $1[1] : nil, vertexA: $0[0], vertexB: $0[1]) }
            objects.append(Object3D(name: b.name.isEmpty ? "box\(n)" : b.name, isVisible: true, vertices: vertices, faces: faces, edges: edges))
            parts += lines.map { Part(object: n, bounds: MMRect(x: 0, y: Double(n) * 60, width: x, height: 50), name: "", lines: $0) }
        }
        return document(objects, parts, scale: scale, materials: materials)
    }
}
