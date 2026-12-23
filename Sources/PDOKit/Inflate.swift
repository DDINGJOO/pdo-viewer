import Compression
import Foundation

/// Inflates a zlib stream (RFC 1950) that must expand to exactly `expectedSize` bytes.
func inflateZlib(_ input: ArraySlice<UInt8>, expectedSize: Int) -> [UInt8]? {
    guard input.count > 2, expectedSize > 0 else { return nil }
    let header = Array(input.prefix(2))
    guard header[0] & 0x0F == 8, (Int(header[0]) << 8 | Int(header[1])) % 31 == 0, header[1] & 0x20 == 0
    else { return nil }
    let deflated = Array(input.dropFirst(2))
    // One spare byte exposes streams that are longer than promised.
    var output = [UInt8](repeating: 0, count: expectedSize + 1)
    let written = compression_decode_buffer(
        &output, output.count, deflated, deflated.count, nil, COMPRESSION_ZLIB)
    guard written == expectedSize else { return nil }
    output.removeLast()
    return output
}
