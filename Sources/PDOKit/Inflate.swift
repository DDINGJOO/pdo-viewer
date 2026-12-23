import Compression
import Foundation

/// Inflates a zlib stream (RFC 1950) that must expand to exactly `expectedSize` bytes.
func inflateZlib(_ input: ArraySlice<UInt8>, expectedSize: Int) -> Data? {
    guard input.count > 6, expectedSize > 0 else { return nil }
    let header = Array(input.prefix(2))
    guard header[0] & 0x0F == 8, (Int(header[0]) << 8 | Int(header[1])) % 31 == 0, header[1] & 0x20 == 0
    else { return nil }
    let deflated = Array(input.dropFirst(2))
    // One spare byte exposes streams that are longer than promised.
    var output = Data(count: expectedSize + 1)
    let written = output.withUnsafeMutableBytes { out in
        compression_decode_buffer(out.bindMemory(to: UInt8.self).baseAddress!, expectedSize + 1,
                                  deflated, deflated.count, nil, COMPRESSION_ZLIB)
    }
    guard written == expectedSize else { return nil }
    output.removeLast()
    // The checksum follows the compressed data and is stored most significant byte first.
    let stored = input.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    return adler32(output) == stored ? output : nil
}

func adler32(_ data: Data) -> UInt32 {
    var a: UInt32 = 1, b: UInt32 = 0
    data.withUnsafeBytes { bytes in
        var i = 0
        while i < bytes.count {
            // 5552 is the longest run that cannot overflow 32 bits.
            for j in i..<min(i + 5552, bytes.count) { a &+= UInt32(bytes[j]); b &+= a }
            a %= 65521; b %= 65521
            i += 5552
        }
    }
    return b << 16 | a
}
