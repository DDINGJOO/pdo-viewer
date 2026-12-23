import Foundation
import simd

/// Rectangle in millimetres, y pointing down, as stored in the file.
public struct MMRect: Equatable, Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

public struct RGBA: Equatable, Sendable {
    public var r, g, b, a: Float
    public init(r: Float, g: Float, b: Float, a: Float) { self.r = r; self.g = g; self.b = b; self.a = a }
}

public struct Corner: Equatable, Sendable {
    public var vertex: Int
    /// Position in millimetres relative to the part's bounds.
    public var position: SIMD2<Double>
    public var uv: SIMD2<Double>
    /// Glue flap on the edge from this corner to the next one.
    public var hasFlap: Bool
    public var flapHeight: Double
    public var flapAngleStart: Double
    public var flapAngleEnd: Double
}

public struct Face: Equatable, Sendable {
    /// `nil` when the face has no material.
    public var material: Int?
    /// `nil` when the face is not placed in the pattern.
    public var part: Int?
    /// Empty when the stored face was invalid; the slot is kept so indices stay correct.
    public var corners: [Corner]
}

public struct Edge: Equatable, Sendable {
    public var faceA: Int
    public var faceB: Int?
    public var vertexA: Int
    public var vertexB: Int
}

public struct Object3D: Equatable, Sendable {
    public var name: String
    public var isVisible: Bool
    public var vertices: [SIMD3<Double>]
    public var faces: [Face]
    public var edges: [Edge]
}

public struct Texture: Equatable, Sendable {
    public var width, height: Int
    /// Tightly packed RGB rows, top row first.
    public var rgb: Data
}

public struct Material: Equatable, Sendable {
    public var name: String
    public var color3D: RGBA
    public var color2D: RGBA
    public var texture: Texture?
}

public struct PatternLine: Equatable, Sendable {
    public struct End: Equatable, Sendable {
        public var face: Int
        public var vertex: Int
        public init(face: Int, vertex: Int) { self.face = face; self.vertex = vertex }
    }
    public var isHidden: Bool
    /// Raw line type. 0 means "decide from the 3D angle".
    public var type: Int
    public var first: End
    /// Present when the line joins two faces of the same part, i.e. it is folded and not cut.
    public var second: End?
}

public struct Part: Equatable, Sendable {
    public var object: Int
    public var bounds: MMRect
    public var name: String
    public var lines: [PatternLine]
}

public struct TextBlock: Equatable, Sendable {
    public var bounds: MMRect
    public var lineSpacing: Double
    public var color: RGBA
    public var fontSize: Int
    public var fontName: String
    public var lines: [String]
}

public struct PlacedImage: Equatable, Sendable {
    public var bounds: MMRect
    public var texture: Texture
}

public struct Unfolding: Equatable, Sendable {
    /// Millimetres per 3D model unit.
    public var scale: Double
    public var bounds: MMRect
    public var parts: [Part]
    public var texts: [TextBlock]
    public var imagesAbove: [PlacedImage]
    public var imagesBelow: [PlacedImage]
}

public enum LineStyle: Int, Sendable { case solid = 0, none, dotted }

public struct PageSettings: Equatable, Sendable {
    public var showFlaps = true
    public var hideFlatFolds = true
    /// Folds whose opening angle is at least this many degrees count as flat.
    public var flatFoldAngle = 175.0
    public var mountainStyle = LineStyle.solid
    public var valleyStyle = LineStyle.solid
    public var cutStyle = LineStyle.solid
    public var paperWidth = 210.0
    public var paperHeight = 297.0
    public var marginSide = 15.0
    public var marginTop = 15.0
    public var author = ""
    public var comment = ""
    public init() {}
}

/// Something in the file that could not be used. The rest of the document is still valid.
public enum PDOWarning: Equatable, Sendable {
    case noUnfolding
    case invalidFaces(Int)
    case invalidEdges(Int)
    case invalidLines(Int)
    case unreadableTexture(material: String)
    case unreadableImages(Int)
    case unreadableSettings
    case unknownPaperType(Int)
    case unknownLineTypes(Int)
    case unknownLineStyles(Int)
    /// The file does not say which language its texts are in, so accented or Asian letters may be wrong.
    case guessedTextEncoding

    // Found when the pattern is worked out, see `PDODocument.gaps`.
    /// Parts the author moved off the paper. They are not printed.
    case partsOffSheet(Int)
    /// Parts at impossible positions, which are on no sheet at all.
    case partsWithoutSheet(Int)
    /// Faces of the model that belong to no part, so they are missing from pattern and assembly.
    case facesWithoutPart(Int)
    /// Edges inside a part that are neither a fold nor a cut, so nothing can be said about them.
    case unresolvedEdges(Int)
}

extension PDODocument {
    /// What a builder would miss when relying on the pattern, the print or the assembly plan alone.
    public func gaps(geometry: PatternGeometry, layout: PageLayout, plan: AssemblyPlan) -> [PDOWarning] {
        guard unfolding != nil else { return [] }
        var result: [PDOWarning] = []
        let drawn = geometry.parts.indices.filter { !geometry.parts[$0].faces.isEmpty }
        let off = drawn.count { layout.pageOfPart[$0].map { layout.pages[$0].isOffSheet } ?? false }
        let lost = drawn.count { layout.pageOfPart[$0] == nil }
        let loose = objects.reduce(0) { $0 + $1.faces.count { $0.part == nil && !$0.corners.isEmpty } }
        if off > 0 { result.append(.partsOffSheet(off)) }
        if lost > 0 { result.append(.partsWithoutSheet(lost)) }
        if loose > 0 { result.append(.facesWithoutPart(loose)) }
        if plan.unresolvedEdges > 0 { result.append(.unresolvedEdges(plan.unresolvedEdges)) }
        return result
    }
}

public struct PDODocument: Sendable {
    public var version: Int
    public var build: Int
    public var application: String
    /// The author restricted editing in Pepakura Designer. Viewing is unaffected.
    public var isEditLocked: Bool
    public var objects: [Object3D]
    public var materials: [Material]
    public var unfolding: Unfolding?
    public var settings: PageSettings
    public var warnings: [PDOWarning]
}
