import CoreGraphics
import Foundation
import PDOKit

public enum PDFExporter {
    /// Renders sheets at exactly 1:1.
    public static func data(renderer: PatternRenderer, layout: PageLayout, pages: [PageLayout.Page]) -> Data? {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: layout.paperWidth * pointsPerMillimetre,
                         height: layout.paperHeight * pointsPerMillimetre)
        guard !pages.isEmpty, let consumer = CGDataConsumer(data: output),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        for page in pages {
            ctx.beginPDFPage(nil)
            draw(page, renderer: renderer, layout: layout, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return output as Data
    }

    /// Draws one sheet into a y-up context measured in points, with the paper's corner at the origin.
    public static func draw(_ page: PageLayout.Page, renderer: PatternRenderer, layout: PageLayout, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let k = pointsPerMillimetre, area = layout.area(of: page)
        ctx.translateBy(x: 0, y: layout.paperHeight * k)
        ctx.scaleBy(x: k, y: -k)
        ctx.translateBy(x: layout.marginSide - area.x, y: layout.marginTop - area.y)
        ctx.clip(to: area.cgRect.insetBy(dx: -0.1, dy: -0.1))
        renderer.draw(in: ctx, area: area)
    }
}
