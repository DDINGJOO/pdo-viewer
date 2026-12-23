import Foundation

/// The sheets of paper covering the pattern. Sheet (0, 0) starts at the pattern origin and every
/// sheet covers the printable area inside the margins.
public struct PageLayout: Sendable {
    public struct Page: Hashable, Sendable {
        public var column, row: Int
        /// Parts dragged off the paper by the author, which Pepakura Designer does not print.
        public var isOffSheet: Bool { column < 0 || row < 0 }
    }

    public let paperWidth, paperHeight, marginSide, marginTop: Double
    public let pages: [Page]
    /// Main sheet of every part, `nil` for parts without drawable faces.
    public let pageOfPart: [Int?]
    /// Every sheet a part reaches into, in page order.
    public let pagesOfPart: [[Int]]

    public var printableWidth: Double { paperWidth - 2 * marginSide }
    public var printableHeight: Double { paperHeight - 2 * marginTop }

    public init(document: PDODocument, geometry: PatternGeometry) {
        let s = document.settings
        (paperWidth, paperHeight, marginSide, marginTop) = (s.paperWidth, s.paperHeight, s.marginSide, s.marginTop)
        let w = s.paperWidth - 2 * s.marginSide, h = s.paperHeight - 2 * s.marginTop
        // Damaged coordinates must not create millions of sheets. Real patterns stay far below this.
        let limit = 500.0, sheetsOfOneItem = 100, sheetsInTotal = 2000
        func sheets(_ r: MMRect) -> [Page] {
            let slack = 0.05 // ignore overlaps thinner than a printed line
            let c0 = ((r.x + slack) / w).rounded(.down), c1 = ((r.maxX - slack) / w).rounded(.down)
            let r0 = ((r.y + slack) / h).rounded(.down), r1 = ((r.maxY - slack) / h).rounded(.down)
            guard [c0, c1, r0, r1].allSatisfy({ abs($0) <= limit }),
                  (max(c0, c1) - c0 + 1) * (max(r0, r1) - r0 + 1) <= Double(sheetsOfOneItem) else { return [] }
            return (Int(r0)...max(Int(r0), Int(r1))).flatMap { row in
                (Int(c0)...max(Int(c0), Int(c1))).map { Page(column: $0, row: row) }
            }
        }
        var used = Set<Page>()
        func use(_ new: [Page]) -> [Page] {
            let more = used.union(new)
            guard more.count <= sheetsInTotal else { return [] }
            used = more
            return new
        }
        let ofPart = geometry.parts.map { $0.faces.isEmpty ? [] : use(sheets($0.bounds)) }
        if let u = document.unfolding {
            for r in u.texts.map(\.bounds) + (u.imagesAbove + u.imagesBelow).map(\.bounds)
            where [r.x, r.y, r.width, r.height].allSatisfy(\.isFinite) { _ = use(sheets(r)) }
        }
        let ordered = used.sorted {
            ($0.isOffSheet ? 1 : 0, $0.row, $0.column) < ($1.isOffSheet ? 1 : 0, $1.row, $1.column)
        }
        pages = ordered
        let index = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1, $0) })
        pagesOfPart = ofPart.map { $0.compactMap { index[$0] }.sorted() }
        pageOfPart = zip(geometry.parts, ofPart).map { part, sheets in
            guard !sheets.isEmpty else { return nil }
            let c = ((part.bounds.x + part.bounds.width / 2) / w).rounded(.down)
            let r = ((part.bounds.y + part.bounds.height / 2) / h).rounded(.down)
            let centre = Page(column: Int(c), row: Int(r))
            return index[sheets.contains(centre) ? centre : sheets[0]]
        }
    }

    /// Pattern area covered by a page, in pattern millimetres.
    public func area(of page: Page) -> MMRect {
        MMRect(x: Double(page.column) * printableWidth, y: Double(page.row) * printableHeight,
               width: printableWidth, height: printableHeight)
    }
}
