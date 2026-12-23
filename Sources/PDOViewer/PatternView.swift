import AppKit
import PDOGuide
import PDOKit
import PDORender
import SwiftUI

struct PatternView: NSViewRepresentable {
    @ObservedObject var model: ViewerModel

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var servedFocus = 0, servedAction = 0 }

    func makeNSView(context: Context) -> NSScrollView { Self.scrollView(model) }

    static func scrollView(_ model: ViewerModel) -> NSScrollView {
        let canvas = PatternCanvas(model)
        let scroll = NSScrollView()
        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            canvas, selector: #selector(PatternCanvas.zoomMayHaveChanged),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.05
        scroll.maxMagnification = 12
        scroll.backgroundColor = .underPageBackgroundColor
        if model.focusRequest == nil { DispatchQueue.main.async { canvas.showFirstPage() } }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let canvas = scroll.documentView as? PatternCanvas else { return }
        canvas.needsDisplay = true
        if let request = model.focusRequest, request.serial != context.coordinator.servedFocus {
            context.coordinator.servedFocus = request.serial
            DispatchQueue.main.async { canvas.reveal(request.part) }
        }
        if let action = model.patternAction, action.serial != context.coordinator.servedAction {
            context.coordinator.servedAction = action.serial
            canvas.perform(action.kind)
        }
    }
}

/// Keeps small patterns in the middle of the view.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let size = documentView?.frame.size else { return r }
        if r.width > size.width { r.origin.x = (size.width - r.width) / 2 }
        if r.height > size.height { r.origin.y = (size.height - r.height) / 2 }
        return r
    }
}

/// All sheets side by side. One view point is one printed point, so 100 % is life size on paper.
final class PatternCanvas: NSView {
    private let model: ViewerModel
    private let frames: [CGRect] // paper rectangles in view points, same order as layout.pages
    private var layout: PageLayout { model.pattern.layout }
    private let k = pointsPerMillimetre
    private var drawnZoom: CGFloat = 0

    /// Line widths depend on the zoom, so every sheet has to be drawn again when it changes.
    @objc func zoomMayHaveChanged() {
        guard let zoom = enclosingScrollView?.magnification, zoom != drawnZoom else { return }
        drawnZoom = zoom
        needsDisplay = true
    }

    init(_ model: ViewerModel) {
        self.model = model
        let layout = model.pattern.layout, k = pointsPerMillimetre
        let w = layout.paperWidth * k, h = layout.paperHeight * k, gap = 24.0
        let main = layout.pages.filter { !$0.isOffSheet }
        let c0 = main.map(\.column).min() ?? 0, r0 = main.map(\.row).min() ?? 0
        let rows = (main.map(\.row).max() ?? -1) - r0 + 1
        var extra = 0
        frames = layout.pages.map { page in
            var column = page.column - c0, row = page.row - r0
            if page.isOffSheet { column = extra; row = rows; extra += 1 } // own row at the bottom
            return CGRect(x: gap + Double(column) * (w + gap), y: gap + Double(row) * (h + gap), width: w, height: h)
        }
        let size = frames.reduce(CGRect(x: 0, y: 0, width: 1, height: 1)) { $0.union($1) }
        super.init(frame: CGRect(x: 0, y: 0, width: size.maxX + gap, height: size.maxY + gap))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Unfolded pattern"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    private func offset(_ page: Int) -> CGPoint {
        let area = layout.area(of: layout.pages[page])
        return CGPoint(x: frames[page].minX + (layout.marginSide - area.x) * k,
                       y: frames[page].minY + (layout.marginTop - area.y) * k)
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let zoom = max(0.01, enclosingScrollView?.magnification ?? 1)
        var options = PatternRenderer.Options()
        options.lineWidth = max(0.12, 0.6 / (zoom * k)) // stays visible when zoomed out
        options.selected = model.step == nil ? model.selected : nil
        if let step = model.step {
            options.emphasized = Set([step.part] + step.joins.map(\.otherPart))
            options.selected = step.part
            options.marks = model.marks
            options.markFontSize = min(4, 12 / (zoom * k))
        }
        for (i, frame) in frames.enumerated() where frame.insetBy(dx: -20, dy: -20).intersects(dirty) {
            let page = layout.pages[i], area = layout.area(of: page)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: CGColor(gray: 0, alpha: 0.3))
            ctx.setFillColor(.white)
            ctx.fill(frame)
            ctx.restoreGState()

            let title = page.isOffSheet
                ? String(localized: "Page \(i + 1): outside the paper, not printed") : String(localized: "Page \(i + 1)")
            title.draw(at: CGPoint(x: frame.minX + 8, y: frame.minY + 6), withAttributes: [
                .font: NSFont.systemFont(ofSize: 10), .foregroundColor: page.isOffSheet ? NSColor.systemRed : .gray])

            ctx.saveGState()
            let o = offset(i)
            ctx.translateBy(x: o.x, y: o.y)
            ctx.scaleBy(x: k, y: k)
            ctx.clip(to: area.cgRect.insetBy(dx: -0.3, dy: -0.3))
            let visible = dirty.offsetBy(dx: -o.x, dy: -o.y).applying(CGAffineTransform(scaleX: 1 / k, y: 1 / k))
                .intersection(area.cgRect)
            if !visible.isNull {
                model.pattern.renderer.draw(in: ctx, area: MMRect(
                    x: visible.minX, y: visible.minY, width: visible.width, height: visible.height), options: options)
            }
            ctx.restoreGState()
        }
    }

    // MARK: Mouse

    /// Point of the pattern that was grabbed; it stays under the pointer while dragging.
    private var grabbed: CGPoint?
    private var pressed = CGPoint.zero // in the window
    private var isDragging = false

    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        pressed = event.locationInWindow
        grabbed = convert(pressed, from: nil)
        endDrag() // the last release may have been missed, for example during a system dialog
    }

    override func mouseDragged(with event: NSEvent) {
        guard let scroll = enclosingScrollView, let grabbed else { return }
        let p = event.locationInWindow
        if !isDragging {
            guard hypot(p.x - pressed.x, p.y - pressed.y) >= 4 else { return } // an unsteady click
            isDragging = true
            NSCursor.closedHand.push()
        }
        let clip = scroll.contentView, now = convert(p, from: nil)
        let moved = clip.bounds.offsetBy(dx: grabbed.x - now.x, dy: grabbed.y - now.y)
        clip.scroll(to: clip.constrainBoundsRect(moved).origin)
        scroll.reflectScrolledClipView(clip)
    }

    @discardableResult
    private func endDrag() -> Bool {
        guard isDragging else { return false }
        isDragging = false
        NSCursor.pop()
        return true
    }

    /// Mice cannot pinch, so the wheel zooms with ⌘ held down.
    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command), let scroll = enclosingScrollView else { return super.scrollWheel(with: event) }
        scroll.setMagnification(scroll.magnification * event.zoomFactor, centeredAt: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        grabbed = nil
        if endDrag() { return }
        guard event.clickCount == 1 else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard let page = frames.firstIndex(where: { $0.contains(p) }) else { model.pick(nil, scroll: false); return }
        let o = offset(page)
        model.pick(part(at: SIMD2((p.x - o.x) / k, (p.y - o.y) / k)), scroll: false)
    }

    private func part(at p: SIMD2<Double>) -> Int? {
        // Later parts are drawn on top.
        model.pattern.geometry.parts.lastIndex { part in
            part.bounds.cgRect.contains(p.cgPoint) && (part.faces.map(\.points) + part.flaps).contains { contains($0, p) }
        }
    }

    private func contains(_ polygon: [SIMD2<Double>], _ p: SIMD2<Double>) -> Bool {
        var inside = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
        }
        return inside
    }

    func showFirstPage() { if let first = frames.first { fit(first) } }
    private func fit(_ page: CGRect) { enclosingScrollView?.magnify(toFit: page.insetBy(dx: -16, dy: -16)) }

    func perform(_ action: ViewerModel.ViewAction) {
        guard let scroll = enclosingScrollView else { return }
        let middle = CGPoint(x: scroll.contentView.bounds.midX, y: scroll.contentView.bounds.midY)
        switch action {
        case .zoom(let factor): scroll.setMagnification(scroll.magnification * factor, centeredAt: middle)
        case .fit:
            func distance(_ page: CGRect) -> CGFloat { hypot(page.midX - middle.x, page.midY - middle.y) }
            if let page = frames.min(by: { distance($0) < distance($1) }) { fit(page) }
        case .turnAround: break // paper has no other side here
        }
    }

    func reveal(_ part: Int) {
        guard let scroll = enclosingScrollView, let page = layout.pageOfPart[part] else { return }
        let o = offset(page), b = model.pattern.geometry.parts[part].bounds
        let rect = CGRect(x: o.x + b.x * k, y: o.y + b.y * k, width: b.width * k, height: b.height * k)
        let pad = 10 + 0.15 * max(rect.width, rect.height)
        let target = rect.insetBy(dx: -pad, dy: -pad)
        let view = scroll.contentSize
        guard view.width > 0, view.height > 0 else { return }
        let zoom = min(scroll.maxMagnification, max(0.2, min(view.width / target.width, view.height / target.height)))
        scroll.setMagnification(zoom, centeredAt: CGPoint(x: rect.midX, y: rect.midY))
        // setMagnification only centres when the zoom changes.
        let size = scroll.contentView.bounds.size
        scroll.contentView.scroll(to: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        scroll.reflectScrolledClipView(scroll.contentView)
        needsDisplay = true
    }
}
