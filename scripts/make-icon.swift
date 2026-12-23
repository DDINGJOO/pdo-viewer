// Draws App/AppIcon.icns: a folded paper box next to its unfolded edges.
// usage: swift scripts/make-icon.swift
import AppKit

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.addPath(tile); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        CGColor(red: 0.16, green: 0.47, blue: 0.86, alpha: 1), CGColor(red: 0.09, green: 0.27, blue: 0.60, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()
    func face(_ p: [(CGFloat, CGFloat)], _ shade: CGFloat) {
        c.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); c.closePath()
        c.setFillColor(CGColor(gray: shade, alpha: 1)); c.fillPath()
    }
    face([(512, 790), (752, 660), (512, 530), (272, 660)], 1.0)
    face([(272, 660), (512, 530), (512, 250), (272, 380)], 0.90)
    face([(752, 660), (512, 530), (512, 250), (752, 380)], 0.78)
    c.setStrokeColor(CGColor(red: 0.95, green: 0.45, blue: 0.10, alpha: 1))
    c.setLineWidth(20); c.setLineCap(.round); c.setLineDash(phase: 0, lengths: [46, 38])
    for (a, b) in [((512.0, 530.0), (512.0, 250.0)), ((512, 530), (272, 660)), ((512, 530), (752, 660))] {
        c.move(to: CGPoint(x: a.0, y: a.1)); c.addLine(to: CGPoint(x: b.0, y: b.1))
    }
    c.strokePath()
    return rep.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "App/AppIcon.icns"]
try tool.run(); tool.waitUntilExit()
exit(tool.terminationStatus)
