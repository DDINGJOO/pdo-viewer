import Foundation

public enum PDOError: Error, Equatable, Sendable {
    case notPDO
    case unsupportedVersion(Int)
    case corrupt(offset: Int, reason: String)
}

/// Bounds-checked little-endian reader. Every read either succeeds or throws `PDOError.corrupt`.
struct BinaryReader {
    private let bytes: [UInt8]
    private(set) var offset = 0

    /// Value added to every stored string byte (format 5 and later).
    var stringShift: UInt8 = 0
    /// Two bytes per character (UTF-16LE) instead of a Windows code page.
    var wideStrings = false
    var narrowEncoding = BinaryReader.encoding(windowsCodePage: 932)

    init(_ data: Data) { bytes = [UInt8](data) }

    var remaining: Int { bytes.count - offset }

    static func encoding(windowsCodePage page: UInt32) -> String.Encoding {
        let cf = CFStringConvertWindowsCodepageToEncoding(page)
        guard cf != kCFStringEncodingInvalidId else { return .isoLatin1 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    mutating func seek(to newOffset: Int) {
        precondition((0...bytes.count).contains(newOffset))
        offset = newOffset
    }

    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= remaining else {
            throw PDOError.corrupt(offset: offset, reason: "needs \(count) bytes, \(remaining) left")
        }
        defer { offset += count }
        return bytes[offset..<offset + count]
    }

    private mutating func integer<T: FixedWidthInteger>(_: T.Type) throws -> T {
        var value: T = 0
        for (i, byte) in try take(MemoryLayout<T>.size).enumerated() {
            value |= T(truncatingIfNeeded: byte) << (8 * i)
        }
        return value
    }

    mutating func u8() throws -> UInt8 { try integer(UInt8.self) }
    mutating func bool() throws -> Bool { try u8() != 0 }
    mutating func i16() throws -> Int { Int(try integer(Int16.self)) }
    mutating func i32() throws -> Int { Int(try integer(Int32.self)) }
    mutating func f32() throws -> Float { Float(bitPattern: try integer(UInt32.self)) }
    mutating func f64() throws -> Double { Double(bitPattern: try integer(UInt64.self)) }
    mutating func f64s(_ n: Int) throws -> [Double] { try (0..<n).map { _ in try f64() } }

    func peekI32() -> Int? {
        var copy = self
        return try? copy.i32()
    }

    /// Reads an element count and rejects values that could not fit in the rest of the file,
    /// so damaged counts never turn into huge allocations.
    mutating func count(minimumItemSize: Int, of what: String) throws -> Int {
        let start = offset
        let n = try i32()
        guard n >= 0, n <= remaining / max(1, minimumItemSize) else {
            throw PDOError.corrupt(offset: start, reason: "impossible \(what) count \(n)")
        }
        return n
    }

    mutating func list<T>(
        minimumItemSize: Int, of what: String, _ item: (inout BinaryReader) throws -> T
    ) throws -> [T] {
        let n = try count(minimumItemSize: minimumItemSize, of: what)
        var result: [T] = []
        result.reserveCapacity(n)
        for _ in 0..<n { result.append(try item(&self)) }
        return result
    }

    mutating func string(shifted: Bool = true) throws -> String {
        let raw = Array(try take(try count(minimumItemSize: 1, of: "string byte")))
        var text = shifted && stringShift != 0 ? raw.map { $0 &- stringShift } : raw
        // The terminator is stored shifted by some writers and as a plain zero by others.
        let unit = wideStrings ? 2 : 1
        if raw.count >= unit,
           raw.suffix(unit).allSatisfy({ $0 == 0 }) || text.suffix(unit).allSatisfy({ $0 == 0 }) {
            text.removeLast(unit)
        }
        let data = Data(text)
        if wideStrings { return String(decoding: text.utf16LE, as: UTF16.self) }
        return String(data: data, encoding: narrowEncoding)
            ?? String(data: data, encoding: .isoLatin1) ?? ""
    }
}

private extension Array where Element == UInt8 {
    var utf16LE: [UInt16] {
        stride(from: 0, to: count - 1, by: 2).map { UInt16(self[$0]) | UInt16(self[$0 + 1]) << 8 }
    }
}
