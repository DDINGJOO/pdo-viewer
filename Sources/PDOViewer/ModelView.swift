import PDOGuide
import PDOKit
import SceneKit
import SwiftUI
import simd

struct ModelView: NSViewRepresentable {
    @ObservedObject var model: ViewerModel

    /// What decides the camera framing. The camera only moves when this changes, so turning the
    /// model by hand survives stepping within a group.
    fileprivate struct Framing: Equatable { var group: Int?, whole: Bool }
    fileprivate struct State: Equatable { var step: Int?, whole: Bool, selected: Int? }

    @MainActor final class Coordinator: NSObject {
        let model: ViewerModel
        let content: ModelScene
        fileprivate var framing: Framing?
        fileprivate var servedAction = 0
        fileprivate var state: State?

        init(_ model: ViewerModel) {
            self.model = model
            content = ModelScene(model.pattern)
        }

        @objc func clicked(_ gesture: NSClickGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [
                .searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true, .backFaceCulling: false])
            model.pick(hits.lazy.compactMap { self.content.part(of: $0.node) }.first, scroll: true)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> ZoomingSceneView {
        let view = ZoomingSceneView()
        view.scene = context.coordinator.content.scene
        if model.isTurned { ZoomingSceneView.turnAround(context.coordinator.content.camera, about: .zero) }
        view.pointOfView = context.coordinator.content.camera
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitArcball
        view.backgroundColor = .windowBackgroundColor
        view.antialiasingMode = .multisampling4X
        view.setAccessibilityLabel(String(localized: "3D model"))
        view.addGestureRecognizer(NSClickGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.clicked)))
        return view
    }

    func updateNSView(_ view: ZoomingSceneView, context: Context) {
        let c = context.coordinator
        let step = model.step == nil ? nil : model.stepIndex
        let whole = step != nil && model.showsWholeModel
        let state = State(step: step, whole: whole, selected: model.selected)
        if c.state != state {
            c.state = state
            if let step { c.content.show(step: step, wholeModel: whole) } else { c.content.showAll(selected: model.selected) }
        }
        let framing = Framing(group: model.step?.group, whole: whole)
        if c.framing != framing {
            c.framing = framing
            frame(view, c, step: step, whole: whole)
        }
        if let action = model.modelAction, action.serial != c.servedAction {
            c.servedAction = action.serial
            switch action.kind {
            case .zoom(let factor): view.zoom(by: factor)
            case .fit: frame(view, c, step: step, whole: whole)
            case .turnAround: if let eye = view.pointOfView { ZoomingSceneView.turnAround(eye, about: SIMD3(view.defaultCameraController.target)) }
            }
        }
    }

    /// Moves the camera back or forth until everything shown fits; the direction stays as it is.
    private func frame(_ view: ZoomingSceneView, _ c: Coordinator, step: Int?, whole: Bool) {
        let (centre, radius) = c.content.bounds(step: step, wholeModel: whole)
        guard let eye = view.pointOfView, let lens = eye.camera else { return }
        let distance = Float(radius / sin(lens.fieldOfView / 2 * .pi / 180) * 1.1)
        eye.simdWorldPosition = SIMD3<Float>(centre) - eye.simdWorldFront * distance
        view.defaultCameraController.target = SCNVector3(centre)
        view.fittingDistance = distance
    }
}

extension NSEvent {
    /// How much a turn of the wheel enlarges, as a factor.
    var zoomFactor: Double {
        // Slowly turned mouse wheels report a tenth of a line per notch, which would hardly be noticed.
        let lines = scrollingDeltaY == 0 ? 0 : copysign(max(1, abs(scrollingDeltaY)), scrollingDeltaY) / 10
        return exp(max(-0.5, min(0.5, hasPreciseScrollingDeltas ? scrollingDeltaY / 200 : lines)))
    }
}

/// SceneKit pushes the model up and down with the wheel and zooms only by pinching, which mice cannot do.
final class ZoomingSceneView: SCNView {
    /// Distance from which everything shown fits into the view. Blocks can be thousands of times smaller than models.
    var fittingDistance: Float = 30

    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) else { return super.scrollWheel(with: event) }
        zoom(by: event.zoomFactor)
    }

    func zoom(by factor: Double) {
        guard let eye = pointOfView else { return }
        let target = SIMD3<Float>(defaultCameraController.target), away = eye.simdWorldPosition - target, now = simd_length(away)
        guard now > 0 else { return }
        // Whoever pinched beyond the limits must not be thrown back.
        let distance = min(max(now, fittingDistance * 10), max(min(now, fittingDistance / 50), now / Float(factor)))
        eye.simdWorldPosition = target + away / now * distance
    }

    /// Looks at the same spot from the opposite side, keeping the height.
    static func turnAround(_ eye: SCNNode, about target: SIMD3<Float>) {
        let half = simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0))
        eye.simdWorldPosition = target + half.act(eye.simdWorldPosition - target)
        eye.simdWorldOrientation = half * eye.simdWorldOrientation
    }
}
