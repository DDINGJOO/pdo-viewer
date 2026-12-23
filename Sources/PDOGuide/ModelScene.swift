import AppKit
import PDOKit
import PDORender
import SceneKit
import simd

/// The 3D model with one node per part, so parts can be shown, highlighted and picked separately.
package final class ModelScene {
    package let scene = SCNScene()
    package let camera = SCNNode()
    private var partNodes: [Int: SCNNode] = [:]
    private var original: [Int: [SCNMaterial]] = [:]
    private var hiddenParts = Set<Int>()
    private let loose = SCNNode() // faces that belong to no part
    private let joints = SCNNode()
    private let pattern: LoadedPattern
    private var centre = SIMD3<Double>.zero
    private var unit = 1.0

    private static let line = material(NSColor(white: 0.12, alpha: 1), lit: false)
    private static let clear: SCNMaterial = { let m = material(.clear, lit: false); m.transparency = 0; return m }()
    private let current: SCNMaterial
    /// Colour of the part being built, chosen to differ from the model's own colours.
    let highlight: Highlight
    private static let white = material(.white, lit: true)
    private static let picked = material(NSColor(srgbRed: 0.35, green: 0.65, blue: 1, alpha: 1), lit: true)
    private static let ghost: SCNMaterial = {
        let m = material(NSColor.systemGray, lit: true)
        m.transparency = 0.10
        m.writesToDepthBuffer = false
        return m
    }()

    private static func material(_ color: NSColor, lit: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.isDoubleSided = true
        m.lightingModel = lit ? .lambert : .constant
        return m
    }

    package init(_ pattern: LoadedPattern) {
        self.pattern = pattern
        let document = pattern.document
        highlight = Highlight.best(for: document)
        current = Self.material(highlight.color, lit: true)
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for o in document.objects {
            for f in o.faces { for c in f.corners {
                low = simd_min(low, o.vertices[c.vertex]); high = simd_max(high, o.vertices[c.vertex])
            } }
        }
        if low.x <= high.x {
            centre = (low + high) / 2
            unit = 10 / max(simd_length(high - low) / 2, 1e-9)
        }
        let materials = document.materials.enumerated().map { i, m -> SCNMaterial in
            let c = m.color3D
            let result = Self.material(NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1), lit: true)
            if let image = pattern.renderer.images[i] {
                result.diffuse.contents = image
                result.diffuse.wrapS = .repeat
                result.diffuse.wrapT = .repeat
                result.diffuse.mipFilter = .linear
            }
            return result
        }
        let plain = Self.material(.white, lit: true)
        func add(_ faces: [(object: Int, face: Int)], edges: [(Int, Int, Int)], to node: SCNNode) -> [SCNMaterial] {
            guard let (geometry, used) = geometry(faces, edges: edges) else { return [] }
            geometry.materials = used.map { $0.map { materials[$0] } ?? plain } + (edges.isEmpty ? [] : [Self.line])
            node.geometry = geometry
            return geometry.materials
        }
        for (i, shape) in pattern.geometry.parts.enumerated() where !shape.faces.isEmpty {
            let object = document.unfolding!.parts[i].object
            let node = SCNNode()
            node.name = String(i)
            let edges = shape.segments.filter { !$0.isHidden }.map { (object, $0.vertexA, $0.vertexB) }
            original[i] = add(shape.faces.map { (object, $0.face) }, edges: edges, to: node)
            partNodes[i] = node
            if !document.objects[object].isVisible { hiddenParts.insert(i) }
            scene.rootNode.addChildNode(node)
        }
        let unplaced = document.objects.enumerated().filter { $0.element.isVisible }.flatMap { o, object in
            object.faces.indices.filter { object.faces[$0].part == nil }.map { (object: o, face: $0) }
        }
        _ = add(unplaced, edges: [], to: loose)
        scene.rootNode.addChildNode(loose)
        scene.rootNode.addChildNode(joints)

        camera.camera = SCNCamera()
        camera.camera!.automaticallyAdjustsZRange = true
        camera.camera!.fieldOfView = 35
        camera.simdLook(at: SIMD3(-0.55, -0.35, -1))
        let head = SCNNode()
        head.light = SCNLight()
        head.light!.type = .directional
        head.light!.intensity = 750
        camera.addChildNode(head)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light!.type = .ambient
        ambient.light!.intensity = 450
        scene.rootNode.addChildNode(ambient)
        scene.rootNode.addChildNode(camera)
    }

    private func position(_ object: Int, _ vertex: Int) -> SIMD3<Double> {
        (pattern.document.objects[object].vertices[vertex] - centre) * unit
    }

    private func geometry(
        _ faces: [(object: Int, face: Int)], edges: [(Int, Int, Int)]
    ) -> (SCNGeometry, [Int?])? {
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], uvs: [CGPoint] = []
        var triangles: [Int?: [Int32]] = [:]
        for (o, f) in faces {
            let face = pattern.document.objects[o].faces[f]
            guard face.corners.count >= 3 else { continue }
            let p = face.corners.map { position(o, $0.vertex) }
            var n = p.indices.reduce(SIMD3<Double>.zero) { $0 + cross(p[$1] - p[0], p[($1 + 1) % p.count] - p[0]) }
            n = simd_length(n) > 0 ? simd_normalize(n) : SIMD3(0, 0, 1)
            // Drop the axis the face points along to triangulate in 2D.
            let a = abs(n)
            let flat = p.map { a.x >= a.y && a.x >= a.z ? SIMD2($0.y, $0.z) : a.y >= a.z ? SIMD2($0.z, $0.x) : SIMD2($0.x, $0.y) }
            let base = Int32(points.count)
            points += p.map { SCNVector3($0) }
            normals += p.map { _ in SCNVector3(n) }
            uvs += face.corners.map { $0.uv.cgPoint }
            for t in triangulate(flat) {
                triangles[face.material, default: []] += [base + Int32(t.0), base + Int32(t.1), base + Int32(t.2)]
            }
        }
        guard !triangles.isEmpty else { return nil }
        let used = triangles.keys.sorted { ($0 ?? -1) < ($1 ?? -1) }
        var elements = used.map { SCNGeometryElement(indices: triangles[$0]!, primitiveType: .triangles) }
        if !edges.isEmpty {
            let base = Int32(points.count)
            for (o, v1, v2) in edges {
                points += [SCNVector3(position(o, v1)), SCNVector3(position(o, v2))]
                normals += [SCNVector3(0, 0, 1), SCNVector3(0, 0, 1)]
                uvs += [.zero, .zero]
            }
            elements.append(SCNGeometryElement(indices: (0..<Int32(edges.count * 2)).map { base + $0 }, primitiveType: .line))
        }
        return (SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals),
                                      SCNGeometrySource(textureCoordinates: uvs)], elements: elements), used)
    }

    // MARK: State

    private enum Look { case normal, current, picked, ghost, colorless, hidden }

    private func set(_ look: Look, _ part: Int) {
        guard let node = partNodes[part], let own = original[part] else { return }
        node.isHidden = look == .hidden
        let replacement: SCNMaterial?
        switch look {
        case .normal, .hidden: replacement = nil
        case .current: replacement = current
        case .picked: replacement = Self.picked
        case .ghost: replacement = Self.ghost
        case .colorless: replacement = Self.white
        }
        node.geometry?.materials = own.map { m in
            guard let replacement else { return m }
            return m === Self.line ? (look == .ghost ? Self.clear : m) : replacement
        }
    }

    package func showAll(selected: Int?) {
        joints.childNodes.forEach { $0.removeFromParentNode() }
        loose.isHidden = false
        for part in partNodes.keys {
            set(part == selected ? .picked : hiddenParts.contains(part) ? .hidden : .normal, part)
        }
    }

    /// Shows the current group up to `index`; the rest of the model is hidden or faint.
    package func show(step index: Int, wholeModel: Bool) {
        let plan = pattern.plan, step = plan.steps[index], group = plan.groups[step.group].steps
        joints.childNodes.forEach { $0.removeFromParentNode() }
        loose.isHidden = true
        for part in partNodes.keys {
            let s = plan.stepOfPart[part] ?? .max
            set(s == index ? .current : group.contains(s) && s < index ? .normal : wholeModel ? .ghost : .hidden, part)
        }
        // On the whole model the part itself has to be visible, not its numbers.
        guard !wholeModel else { return }
        let size = bounds(step: index, wholeModel: false).radius
        for (i, join) in step.joins.enumerated() {
            addJoint(position(join.object, join.vertexA), position(join.object, join.vertexB),
                     label: AssemblyMarks.label(i), color: AssemblyMarks.color(i), size: size)
        }
    }

    /// Shows exactly these parts. Used for printed pictures.
    func show(plain: Set<Int>, current: Set<Int> = [], ghost: Set<Int> = [], joints step: AssemblyStep? = nil, colorless: Bool = false) {
        joints.childNodes.forEach { $0.removeFromParentNode() }
        loose.isHidden = true
        for part in partNodes.keys {
            set(current.contains(part) ? .current : plain.contains(part) ? (colorless ? .colorless : .normal) : ghost.contains(part) ? .ghost : .hidden, part)
        }
        guard let step else { return }
        let size = points(plain.union(current)).reduce((SIMD3<Double>(repeating: .infinity), SIMD3<Double>(repeating: -.infinity))) {
            (simd_min($0.0, $1), simd_max($0.1, $1))
        }
        for (i, join) in step.joins.enumerated() {
            addJoint(position(join.object, join.vertexA), position(join.object, join.vertexB),
                     label: AssemblyMarks.label(i), color: AssemblyMarks.color(i), size: simd_distance(size.0, size.1) / 2)
        }
    }

    /// Moves parts away from where they belong, for exploded pictures.
    func move(_ offsets: [Int: SIMD3<Double>]) {
        for (part, node) in partNodes { node.simdPosition = SIMD3<Float>(offsets[part] ?? .zero) }
    }

    /// Corners of the parts in scene coordinates, where they belong.
    func points(_ parts: Set<Int>) -> [SIMD3<Double>] {
        parts.sorted().flatMap { p -> [SIMD3<Double>] in
            let o = pattern.document.unfolding!.parts[p].object, object = pattern.document.objects[o]
            return pattern.geometry.parts[p].faces.flatMap { object.faces[$0.face].corners.map { position(o, $0.vertex) } }
        }
    }

    private func addJoint(_ a: SIMD3<Double>, _ b: SIMD3<Double>, label: String, color: RGBA, size: Double) {
        let length = simd_distance(a, b)
        guard length > 0 else { return }
        let tint = NSColor(cgColor: color.cgColor) ?? .red
        let rod = SCNCylinder(radius: min(size * 0.007, length * 0.08), height: length)
        rod.radialSegmentCount = 8
        rod.firstMaterial = Self.material(tint, lit: false)
        rod.firstMaterial!.readsFromDepthBuffer = false // stays visible behind paper
        let node = SCNNode(geometry: rod)
        node.simdPosition = SIMD3<Float>((a + b) / 2)
        node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: SIMD3<Float>((b - a) / length))
        node.renderingOrder = 10
        joints.addChildNode(node)

        let side = CGFloat(min(size * 0.085, length * 0.8))
        let badge = SCNPlane(width: side, height: side)
        badge.firstMaterial = Self.material(.white, lit: false)
        badge.firstMaterial!.diffuse.contents = Self.badge(label, tint)
        badge.firstMaterial!.readsFromDepthBuffer = false
        let sign = SCNNode(geometry: badge)
        sign.simdPosition = node.simdPosition
        sign.constraints = [SCNBillboardConstraint()]
        sign.renderingOrder = 11
        joints.addChildNode(sign)
    }

    private static func badge(_ text: String, _ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
            let font = NSFont.boldSystemFont(ofSize: text.count > 2 ? 26 : 36)
            let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
            s.draw(at: NSPoint(x: 32 - s.size().width / 2, y: 32 - s.size().height / 2))
            return true
        }
    }

    // MARK: Camera

    package func bounds(step: Int?, wholeModel: Bool) -> (centre: SIMD3<Double>, radius: Double) {
        var nodes: [SCNNode]
        if let step, !wholeModel {
            nodes = pattern.plan.groups[pattern.plan.steps[step].group].steps
                .compactMap { partNodes[pattern.plan.steps[$0].part] }
        } else {
            // Parts the author hid may lie far away from the visible model.
            nodes = partNodes.filter { step != nil || !hiddenParts.contains($0.key) }.map(\.value)
            if step == nil { nodes.append(loose) }
        }
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for node in nodes where node.geometry != nil {
            let box = node.boundingBox
            low = simd_min(low, SIMD3(box.min)); high = simd_max(high, SIMD3(box.max))
        }
        guard low.x <= high.x else { return (.zero, 10) }
        return ((low + high) / 2, max(simd_length(high - low) / 2, 0.01))
    }

    package func part(of node: SCNNode) -> Int? { node.name.flatMap(Int.init) }
}
