import Foundation

/// Writes synthetic PDO files so tests never need third-party patterns.
/// The model is a strip of `quads` unit squares, bent by `bend` radians at every shared edge.
struct PDOBuilder {
    var version = 6
    var build = 312
    var wide = true
    var shift: UInt8 = 86
    var lateHeaderInV5 = false
    var plainTerminator = false
    var lock = 0
    var quads = 2
    var bend = Double.pi / 2
    /// Part index of each quad. Neighbours in the same part are folded, others are glued.
    var partOfQuad = [0, 0]
    var scale = 10.0
    var texture: (width: Int, height: Int, zlib: [UInt8])?
    var hasUnfolding = true
    var paper = 0
    var landscape = false
    var objectName = "상자", materialName = "종이", textLines = ["흰색", "x4장"]
    var comment = "hello"
    var origin = (x: 5.0, y: 5.0)
    var faceVertexOverride: Int?
    var lineFaceOverride: Int?
    var edgeVertexOverride: Int?
    /// x and u of the very first corner.
    var cornerOverride: (x: Double, u: Double)?
    var locale = "ko-KR", codePageName = "us-ascii"
    /// Windows code page the narrow strings are written in.
    var codePage: UInt32 = 949
    var lineStyles = [0, 2, 0]
    var endMarker = 9999
    /// Designer 6 style ending: optional flag byte, another marker, view transform.
    var transformTail: (hasFlag: Bool, Void)?

    private(set) var out: [UInt8] = []

    private mutating func i32(_ v: Int) { withUnsafeBytes(of: Int32(v).littleEndian) { out += $0 } }
    private mutating func f64(_ v: Double) { withUnsafeBytes(of: v.bitPattern.littleEndian) { out += $0 } }
    private mutating func f32(_ v: Float) { withUnsafeBytes(of: v.bitPattern.littleEndian) { out += $0 } }
    private mutating func u8(_ v: UInt8) { out.append(v) }
    private mutating func str(_ s: String, shifted: Bool = true) {
        let encoding: String.Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertWindowsCodepageToEncoding(codePage)))
        let body = [UInt8](s.data(using: wide ? .utf16LittleEndian : encoding)!)
        let key = shifted && version >= 5 ? shift : 0
        let end = [UInt8](repeating: plainTerminator ? 0 : key, count: wide ? 2 : 1)
        i32(body.count + end.count)
        out += body.map { $0 &+ key } + end
    }

    /// Joint positions along the bent strip.
    var profile: [(x: Double, z: Double)] {
        var p = [(x: 0.0, z: 0.0)], angle = 0.0
        for q in 0..<quads {
            p.append((p[q].x + cos(angle), p[q].z + sin(angle)))
            angle += bend
        }
        return p
    }

    mutating func make() -> Data {
        out = Array("version 3\n".utf8)
        i32(version); i32(wide ? 1 : 0); i32(build)
        if version >= 5 { str("Pepakura Designer \(version - 2)", shifted: false); i32(Int(shift)) }
        str(locale); str(codePageName); i32(lock)
        let digest = String(repeating: "a", count: 32)
        if version == 4 { str(digest) }
        else if version == 5 && !lateHeaderInV5 { str(digest); u8(0); u8(1) }
        else { u8(1); u8(0); str(digest); i32(-2); f64(1); f64(2) }
        for _ in 0..<4 { f64(1) }

        // Object: joint j owns vertices 2j (y=0) and 2j+1 (y=1).
        i32(1); str(objectName); u8(1)
        i32((quads + 1) * 2)
        for j in profile { for y in 0..<2 { f64(j.x); f64(Double(y)); f64(j.z) } }
        i32(quads)
        for q in 0..<quads {
            let first = partOfQuad.firstIndex(of: partOfQuad[q])!
            let x0 = Double(q - first) * scale
            i32(0); i32(partOfQuad[q]); for _ in 0..<4 { f64(0) }
            i32(4)
            let corners = [(2 * q, 0.0, 0.0), (2 * q + 2, 1.0, 0.0), (2 * q + 3, 1.0, 1.0), (2 * q + 1, 0.0, 1.0)]
            for (n, c) in corners.enumerated() {
                i32(n == 0 && q == 0 ? faceVertexOverride ?? c.0 : c.0)
                let odd = n == 0 && q == 0 ? cornerOverride : nil
                f64(odd?.x ?? x0 + c.1 * scale); f64(c.2 * scale); f64(odd?.u ?? c.1); f64(c.2)
                u8(n == 0 ? 1 : 0); f64(3); f64(.pi / 4); f64(.pi / 4)
                for _ in 0..<6 { i32(0) }
            }
        }
        // Shared edges, then the two open ends.
        i32(quads + 1)
        for j in 0...quads {
            i32(j == 0 ? 0 : j - 1); i32(j == 0 || j == quads ? -1 : j)
            i32(j == 0 ? edgeVertexOverride ?? 0 : 2 * j); i32(2 * j + 1); out += [0, 0]; i32(0)
        }

        i32(1); str(materialName); for c in 0..<20 { f32(c == 17 ? 0.5 : 1) }
        if let t = texture { u8(1); i32(t.width); i32(t.height); i32(t.zlib.count); out += t.zlib } else { u8(0) }

        u8(hasUnfolding ? 1 : 0)
        if hasUnfolding { writeUnfolding() }

        if version == 6 { i32(1); i32(2); i32(7); i32(8) }
        for b: UInt8 in [1, 0, 0, 1, 1] { u8(b) }
        i32(175); u8(0); lineStyles.forEach { i32($0) }; i32(5)
        i32(paper); if paper == 11 { f64(300); f64(200) }
        i32(landscape ? 1 : 0); i32(15); i32(10)
        for _ in 0..<12 { f64(1) }
        u8(0); f64(1)
        if version >= 5 { str("author"); str(comment) }
        if let tail = transformTail {
            if tail.hasFlag { u8(1) }
            i32(9998); for _ in 0..<9 { f64(0) }; out += [0, 0, 0, 0]
        } else {
            i32(endMarker)
        }
        return Data(out)
    }

    private mutating func writeUnfolding() {
        f64(scale); u8(0); for _ in 0..<4 { f64(0) }
        let partCount = partOfQuad.max()! + 1
        i32(partCount)
        for p in 0..<partCount {
            let quadsHere = partOfQuad.indices.filter { partOfQuad[$0] == p }
            i32(0)
            f64(origin.x + Double(p) * 100); f64(origin.y); f64(Double(quadsHere.count) * scale); f64(scale)
            if version >= 5 { str("part\(p)") }
            // Per quad: bottom, right (only if cut or last), top, left (only if cut or first).
            var lines: [(Int, Int, (Int, Int)?)] = []
            for q in quadsHere {
                lines.append((q, 2 * q, nil)); lines.append((q, 2 * q + 3, nil))
                if quadsHere.contains(q + 1) { lines.append((q, 2 * q + 2, (q + 1, 2 * q + 3))) }
                else { lines.append((q, 2 * q + 2, nil)) }
                if !quadsHere.contains(q - 1) { lines.append((q, 2 * q + 1, nil)) }
            }
            i32(lines.count)
            for (n, l) in lines.enumerated() {
                u8(0); i32(0); u8(1)
                i32(n == 0 && p == 0 ? lineFaceOverride ?? l.0 : l.0); i32(l.1)
                if let s = l.2 { u8(1); i32(s.0); i32(s.1) } else { u8(0) }
            }
        }
        i32(1)
        for v in [1.0, 2, 30, 10, 1.5] { f64(v) }
        out += [255, 0, 0, 0]; i32(12); str("Gulim"); i32(textLines.count); textLines.forEach { str($0) }
        i32(0); i32(0)
    }
}
