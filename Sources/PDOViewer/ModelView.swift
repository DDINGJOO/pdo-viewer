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

    func makeNSView(context: Context) -> SCNView {
        let view = ZoomingSceneView()
        view.scene = context.coordinator.content.scene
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

    func updateNSView(_ view: SCNView, context: Context) {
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
            let (centre, radius) = c.content.bounds(step: step, wholeModel: whole)
            guard let eye = view.pointOfView, let lens = eye.camera else { return }
            let distance = radius / sin(lens.fieldOfView / 2 * .pi / 180) * 1.1
            eye.simdWorldPosition = SIMD3<Float>(centre) - eye.simdWorldFront * Float(distance)
            view.defaultCameraController.target = SCNVector3(centre)
        }
    }
}

extension NSEvent {
    /// How much a turn of the wheel enlarges, as a factor.
    var zoomFactor: Double {
        exp(max(-0.5, min(0.5, scrollingDeltaY / (hasPreciseScrollingDeltas ? 200 : 10))))
    }
}

/// SceneKit pushes the model up and down with the wheel and zooms only by pinching, which mice cannot do.
final class ZoomingSceneView: SCNView {
    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command), let eye = pointOfView else {
            return super.scrollWheel(with: event)
        }
        let target = SIMD3<Float>(defaultCameraController.target), away = eye.simdWorldPosition - target
        // The whole model is about 20 units across.
        let distance = min(300, max(0.5, simd_length(away) / Float(event.zoomFactor)))
        if simd_length(away) > 0 { eye.simdWorldPosition = target + simd_normalize(away) * distance }
    }
}
