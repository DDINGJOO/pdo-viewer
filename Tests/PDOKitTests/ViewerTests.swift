import AppKit
import Metal
import PDFKit
import SceneKit
import Testing
@testable import PDOGuide
@testable import PDOKit
@testable import PDOViewer

@MainActor @Suite struct ViewerTests {
    /// Three parts in a row; the identifier keeps the saved progress of the tests apart.
    private func pattern(_ id: String = UUID().uuidString) throws -> LoadedPattern {
        try LoadedPattern(Models.sheet(["AAABBC"]), id: id)
    }

    @Test func progressSurvivesReopeningButNotLookingAround() throws {
        let p = try pattern(), first = ViewerModel(p)
        first.mode = .assemble
        first.advance(by: 1)
        first.pick(0, scroll: false) // a click on another part
        #expect((first.stepIndex, first.position.reached) == (0, 1))
        let second = ViewerModel(p)
        #expect(second.mode == .assemble)
        #expect((second.stepIndex, second.step?.part) == (1, 1))
        second.look(at: 2)
        second.continueFromHere()
        #expect(ViewerModel(p).stepIndex == 2)
        #expect(ViewerModel(try pattern()).stepIndex == 0)
    }

    /// The part is what counts: another version of the app may put it at another step.
    @Test func progressFollowsThePartNotTheStep() throws {
        let id = UUID().uuidString, first = ViewerModel(try pattern(id))
        first.mode = .assemble
        first.look(at: 2)
        first.continueFromHere()
        let part = try #require(first.step?.part)
        let turned = Models.sheet(["ABCCCC"]) // now C is the largest and comes first
        let second = ViewerModel(try LoadedPattern(turned, id: id))
        #expect(second.step?.part == part)
        #expect(second.stepIndex == 0)
    }

    /// The pattern in a window that is never shown, zoomed in so that there is something to scroll.
    private func patternWindow(_ model: ViewerModel) -> (NSWindow, NSScrollView, PatternCanvas) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [], backing: .buffered, defer: true)
        let scroll = PatternView.scrollView(model)
        window.contentView = scroll
        scroll.layoutSubtreeIfNeeded()
        scroll.magnification = 2
        scroll.contentView.scroll(to: NSPoint(x: 40, y: 50))
        return (window, scroll, scroll.documentView as! PatternCanvas)
    }

    private func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double, _ window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    @Test func draggingMovesThePaperWithThePointer() throws {
        let model = ViewerModel(try pattern()), (window, scroll, canvas) = patternWindow(model)
        let start = scroll.contentView.bounds.origin, at = canvas.convert(NSPoint(x: 200, y: 150), from: nil)
        canvas.mouseDown(with: mouse(.leftMouseDown, 200, 150, window))
        for i in 1...4 { canvas.mouseDragged(with: mouse(.leftMouseDragged, 200 - Double(i) * 15, 150 + Double(i) * 10, window)) }
        // 60 points left and 40 up on screen are half of that on paper, which is shown twice as large.
        let end = scroll.contentView.bounds.origin
        #expect(abs(end.x - start.x - 30) < 0.6 && abs(end.y - start.y - 20) < 0.6)
        let now = canvas.convert(NSPoint(x: 140, y: 190), from: nil)
        #expect(hypot(now.x - at.x, now.y - at.y) < 0.6)
        canvas.mouseUp(with: mouse(.leftMouseUp, 140, 190, window))
        #expect(model.selected == nil)
        // Moving on without the button changes nothing.
        canvas.mouseDragged(with: mouse(.leftMouseDragged, 10, 10, window))
        #expect(scroll.contentView.bounds.origin == end)
    }

    /// Pulling past the edge and back again must not leave the paper displaced from the pointer.
    @Test func draggingStopsAtTheEdge() throws {
        let (window, scroll, canvas) = patternWindow(ViewerModel(try pattern()))
        let start = scroll.contentView.bounds.origin
        canvas.mouseDown(with: mouse(.leftMouseDown, 100, 100, window))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, 3000, -3000, window))
        #expect(scroll.contentView.bounds.origin == .zero)
        canvas.mouseDragged(with: mouse(.leftMouseDragged, 100, 100, window))
        #expect(abs(scroll.contentView.bounds.origin.x - start.x) < 0.6 && abs(scroll.contentView.bounds.origin.y - start.y) < 0.6)
        canvas.mouseUp(with: mouse(.leftMouseUp, 100, 100, window))
    }

    @Test func clickingStillSelectsEvenWithAShakyHand() throws {
        let model = ViewerModel(try pattern()), (window, scroll, canvas) = patternWindow(model)
        // Middle of the first square, 5 mm into the pattern: 24 points of gap plus the margins.
        let k = 72 / 25.4, layout = model.pattern.layout
        let p = canvas.convert(NSPoint(x: 24 + (layout.marginSide + 5) * k, y: 24 + (layout.marginTop + 5) * k), to: nil)
        let before = scroll.contentView.bounds.origin
        canvas.mouseDown(with: mouse(.leftMouseDown, p.x, p.y, window))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, p.x + 2, p.y - 1, window))
        canvas.mouseUp(with: mouse(.leftMouseUp, p.x + 2, p.y - 1, window))
        #expect(model.selected == 0)
        #expect(scroll.contentView.bounds.origin == before)
    }

    private func wheel(_ lines: Int32, _ flags: CGEventFlags) throws -> NSEvent {
        let e = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
        e.flags = flags
        return try #require(NSEvent(cgEvent: e))
    }

    @Test func wheelBringsTheModelCloserAndBack() throws {
        let view = ZoomingSceneView(frame: NSRect(x: 0, y: 0, width: 100, height: 100)), eye = SCNNode()
        view.scene = SCNScene()
        view.scene!.rootNode.addChildNode(eye)
        view.pointOfView = eye
        eye.camera = SCNCamera()
        eye.simdPosition = SIMD3(3, 4, 30)
        view.defaultCameraController.target = SCNVector3(3, 4, 0)
        view.scrollWheel(with: try wheel(2, []))
        #expect(eye.simdPosition.z < 29 && eye.simdPosition.z > 1)
        #expect(abs(eye.simdPosition.x - 3) < 1e-4 && abs(eye.simdPosition.y - 4) < 1e-4) // straight towards the target
        view.scrollWheel(with: try wheel(-2, []))
        #expect(abs(eye.simdPosition.z - 30) < 0.01)
        for _ in 0..<100 { view.scrollWheel(with: try wheel(9, [])) }
        #expect(eye.simdPosition.z >= 0.49) // never through the target
        for _ in 0..<100 { view.scrollWheel(with: try wheel(-9, [])) }
        #expect(eye.simdPosition.z <= 301)
    }

    /// Blocks can be far smaller than the model, and pinching can go closer than the wheel.
    @Test func wheelNeverMovesTheOtherWay() throws {
        let view = ZoomingSceneView(frame: NSRect(x: 0, y: 0, width: 100, height: 100)), eye = SCNNode()
        view.scene = SCNScene()
        view.scene!.rootNode.addChildNode(eye)
        view.pointOfView = eye
        eye.camera = SCNCamera()
        view.defaultCameraController.target = SCNVector3Zero
        for (fitting, start) in [(0.18, 0.18), (30, 0.1), (30, 5000), (3000, 3000)] as [(Float, Float)] {
            view.fittingDistance = fitting
            eye.simdPosition = SIMD3(0, 0, start)
            view.scrollWheel(with: try wheel(3, []))
            #expect(start == 0.1 ? eye.simdPosition.z == start : eye.simdPosition.z < start)
            eye.simdPosition = SIMD3(0, 0, start)
            view.scrollWheel(with: try wheel(-3, []))
            #expect(start == 5000 ? eye.simdPosition.z == start : eye.simdPosition.z > start)
        }
    }

    @Test func slowlyTurnedWheelStillZooms() throws {
        let e = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        for delta in [0.1, -0.1] {
            e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: delta)
            let slow = try #require(NSEvent(cgEvent: e))
            #expect(abs(slow.scrollingDeltaY - delta) < 0.01)
            #expect(delta > 0 ? slow.zoomFactor > 1.09 : slow.zoomFactor < 0.92)
        }
    }

    @Test func otherSideIsRemembered() throws {
        let p = try pattern(), model = ViewerModel(p), eye = SCNNode()
        eye.simdPosition = SIMD3(1, 5, 10)
        eye.simdLook(at: SIMD3(1, 2, 3))
        let height = eye.simdWorldFront.y
        ZoomingSceneView.turnAround(eye, about: SIMD3(1, 2, 3))
        #expect(simd_distance(eye.simdPosition, SIMD3(1, 5, -4)) < 1e-4)
        #expect(eye.simdWorldFront.z > 0 && abs(eye.simdWorldFront.y - height) < 1e-5)
        model.onModel(.turnAround)
        #expect(ViewerModel(p).isTurned)
        model.onModel(.fit)
        #expect(ViewerModel(p).isTurned)
        model.onModel(.turnAround)
        #expect(!ViewerModel(p).isTurned)
    }

    @Test func buttonsZoomThePattern() throws {
        let (_, scroll, canvas) = patternWindow(ViewerModel(try pattern()))
        let middle = CGPoint(x: scroll.contentView.bounds.midX, y: scroll.contentView.bounds.midY)
        canvas.perform(.zoom(1.5))
        #expect(abs(scroll.magnification - 3) < 0.01)
        #expect(abs(scroll.contentView.bounds.midX - middle.x) < 1 && abs(scroll.contentView.bounds.midY - middle.y) < 1)
        canvas.perform(.fit)
        #expect(scroll.contentView.bounds.height >= canvas.frame.height - 48) // all of the only page
        #expect(scroll.magnification < 1)
    }

    @Test func partsBesideThePaperAreShownOneByOne() throws {
        var doc = Models.boxes([Models.Box(), Models.Box(), Models.Box()])
        for i in [0, 2] { doc.unfolding!.parts[i].bounds.x = -900 }
        let model = ViewerModel(try LoadedPattern(doc, id: UUID().uuidString))
        #expect(model.unprinted == [0, 2])
        var shown: [Int?] = []
        for _ in 0..<3 { model.revealUnprinted(); shown.append(model.focusRequest?.part) }
        #expect(shown == [0, 2, 0])
        #expect(ViewerModel(try pattern()).unprinted == [])
    }

    @Test func wheelZoomsOnlyWithCommand() throws {
        let (_, scroll, canvas) = patternWindow(ViewerModel(try pattern()))
        canvas.scrollWheel(with: try wheel(3, .maskCommand))
        #expect(scroll.magnification > 2.05)
        let zoom = scroll.magnification
        canvas.scrollWheel(with: try wheel(-3, .maskCommand))
        #expect(scroll.magnification < zoom)
        let same = scroll.magnification
        canvas.scrollWheel(with: try wheel(3, []))
        #expect(scroll.magnification == same)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func manualIsWritten() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ViewerModel(try pattern())
        try await model.writeManual(title: "x", to: url)
        #expect(model.manual == .saved(url))
        try FileManager.default.removeItem(at: url)
        try await model.writeManual(title: "x", to: url) // more than once per window
        #expect(PDFDocument(url: url)!.pageCount > 3)
        model.dismissManual()
        #expect(model.manual == nil)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func cancelledManualLeavesTheOldFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("old".utf8).write(to: url)
        let model = ViewerModel(try LoadedPattern(Models.sheet([String](repeating: "ABCDEFGHIJKLMNOPQRSTUVWXYZ", count: 3)), id: "x"))
        var wasWriting = false
        let watch = model.$manual.sink { if case .writing = $0 { wasWriting = true; model.cancelManual() } } // at once
        defer { watch.cancel() }
        try await model.writeManual(title: "x", to: url)
        #expect(wasWriting)
        #expect(model.manual == nil)
        #expect(try Data(contentsOf: url) == Data("old".utf8))
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func failingToSaveIsAnError() async throws {
        let model = ViewerModel(try pattern())
        await #expect(throws: (any Error).self) { try await model.writeManual(title: "x", to: URL(fileURLWithPath: "/nowhere/x.pdf")) }
        #expect(model.manual == nil)
    }
}
