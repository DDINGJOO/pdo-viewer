import AppKit
import PDOKit
import SceneKit
import simd

/// Direction from the model towards the viewer.
struct Viewpoint: Equatable {
    var direction: SIMD3<Double>
    var isFromBehind = false

    /// - Parameter turn: degrees around the vertical axis from the side facing +z to the model's front.
    init(_ x: Double, _ y: Double, _ z: Double, turn: Double, isFromBehind: Bool = false) {
        let a = turn * .pi / 180
        direction = simd_normalize(SIMD3(x * cos(a) + z * sin(a), y, z * cos(a) - x * sin(a)))
        self.isFromBehind = isFromBehind
    }

    static func front(_ turn: Double) -> Viewpoint { Viewpoint(0.55, 0.35, 1, turn: turn) }
    static func back(_ turn: Double) -> Viewpoint { Viewpoint(-0.55, 0.35, -1, turn: turn, isFromBehind: true) }

    /// Tried in this order; an earlier one wins unless a later one shows clearly more.
    static func all(_ turn: Double) -> [Viewpoint] {
        [front(turn), Viewpoint(-0.55, 0.35, 1, turn: turn), Viewpoint(0.55, -0.45, 1, turn: turn), back(turn),
         Viewpoint(0.55, 0.35, -1, turn: turn, isFromBehind: true), Viewpoint(-0.55, -0.45, -1, turn: turn, isFromBehind: true)]
    }

    var right: SIMD3<Double> { simd_normalize(cross(SIMD3(0, 1, 0), direction)) }
    var up: SIMD3<Double> { cross(direction, right) }
}

/// Takes pictures of a `ModelScene` without a window, in parallel projection like a printed manual.
final class Snapshots {
    let model: ModelScene
    private let renderer: SCNRenderer
    private let eye = SCNNode()

    struct Picture {
        var image: CGImage
        /// Position in the picture (0...1, y down) of a point in the scene.
        var place: (SIMD3<Double>) -> CGPoint
    }

    init?(_ model: ModelScene) {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        self.model = model
        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = model.scene
        renderer.pointOfView = eye
        eye.camera = SCNCamera()
        eye.camera!.usesOrthographicProjection = true
        let head = SCNNode()
        head.light = SCNLight()
        head.light!.type = .directional
        head.light!.intensity = 750
        head.simdOrientation = simd_quatf(angle: -0.35, axis: SIMD3(0.4, 1, 0))
        eye.addChildNode(head)
        model.scene.rootNode.addChildNode(eye)
        model.camera.childNodes.forEach { $0.isHidden = true } // the window's own light
        model.scene.background.contents = NSColor.white
    }

    /// - Parameter points: what has to fit in the picture.
    func take(_ view: Viewpoint, fitting points: [SIMD3<Double>], width: Int, height: Int, margin: Double = 0.06) -> Picture? {
        let (r, u, d) = (view.right, view.up, view.direction)
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for p in points {
            let q = SIMD3(simd_dot(p, r), simd_dot(p, u), simd_dot(p, d))
            low = simd_min(low, q); high = simd_max(high, q)
        }
        guard low.x <= high.x, simd_reduce_max(abs(low)).isFinite, simd_reduce_max(abs(high)).isFinite else { return nil }
        let aspect = Double(width) / Double(height), middle = (low + high) / 2
        let half = max((high.y - low.y) / 2, (high.x - low.x) / 2 / aspect, 1e-4) * (1 + 2 * margin)
        // The whole model is about 20 units across, so nothing is ever cut off in front or behind.
        let position = r * middle.x + u * middle.y + d * (middle.z + 100)
        eye.simdTransform = simd_float4x4(
            SIMD4(SIMD3<Float>(r), 0), SIMD4(SIMD3<Float>(u), 0), SIMD4(SIMD3<Float>(d), 0), SIMD4(SIMD3<Float>(position), 1))
        let camera = eye.camera!
        (camera.orthographicScale, camera.zNear, camera.zFar) = (half, 1, 200)
        let shot = renderer.snapshot(atTime: 0, with: CGSize(width: width, height: height), antialiasingMode: .multisampling4X)
        guard let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return Picture(image: image) { p in
            CGPoint(x: 0.5 + (simd_dot(p, r) - middle.x) / (2 * half * aspect), y: 0.5 - (simd_dot(p, u) - middle.y) / (2 * half))
        }
    }

    /// The viewpoint from which the highlighted parts are seen best. Everything else must be shown colorless.
    ///
    /// `usual` is kept unless another one shows clearly more, so that pictures do not keep turning.
    func best(fitting points: [SIMD3<Double>], among views: [Viewpoint], usual: Viewpoint) -> Viewpoint {
        var best = (view: usual, score: -1.0)
        for view in views {
            guard let small = take(view, fitting: points, width: 96, height: 96)?.image else { continue }
            let score = Double(Self.highlighted(small)) * (view == usual ? 1.6 : 1)
            if score > best.score * 1.05 { best = (view, score) }
        }
        return best.view
    }

    /// Number of pixels in the highlight colour, the only color in a colorless scene.
    private static func highlighted(_ image: CGImage) -> Int {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        return px.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return stride(from: 0, to: w * h * 4, by: 4).count { i in
                let (r, g, b) = (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
                return max(r, g, b) - min(r, g, b) > 40
            }
        }
    }
}
