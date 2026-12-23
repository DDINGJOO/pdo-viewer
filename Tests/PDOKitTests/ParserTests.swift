import Compression
import Foundation
import Testing
@testable import PDOKit

private func zlib(_ bytes: [UInt8]) -> [UInt8] {
    var buffer = [UInt8](repeating: 0, count: bytes.count + 1024)
    let n = compression_encode_buffer(&buffer, buffer.count, bytes, bytes.count, nil, COMPRESSION_ZLIB)
    return [0x78, 0x9C] + buffer[..<n] + [0, 0, 0, 0]
}

private func parse(_ configure: (inout PDOBuilder) -> Void = { _ in }) throws -> PDODocument {
    var b = PDOBuilder()
    configure(&b)
    return try PDOParser.parse(b.make())
}

@Suite struct ParserTests {
    @Test(arguments: [(4, false, false), (5, false, false), (5, false, true), (6, true, false), (6, false, false)])
    func readsEveryKnownVariant(version: Int, wide: Bool, lateHeader: Bool) throws {
        let d = try parse { $0.version = version; $0.wide = wide; $0.lateHeaderInV5 = lateHeader }
        #expect(d.version == version)
        #expect(d.warnings == [])
        #expect(d.objects.map(\.name) == ["상자"])
        #expect(d.objects[0].vertices.count == 6)
        #expect(d.objects[0].faces.map(\.part) == [0, 0])
        #expect(d.materials[0].name == "종이")
        #expect(d.materials[0].color2D == RGBA(r: 0.5, g: 1, b: 1, a: 1))
        let u = try #require(d.unfolding)
        #expect(u.scale == 10)
        #expect(u.parts.map(\.name) == [version == 4 ? "" : "part0"])
        #expect(u.parts[0].lines.filter { $0.second != nil }.count == 1)
        #expect(u.texts[0].lines == ["흰색", "x4장"])
        #expect(d.settings.marginTop == 10)
        #expect(d.settings.valleyStyle == .dotted)
        #expect(d.settings.comment == (version == 4 ? "" : "hello"))
    }

    @Test func unshiftedTerminatorIsRemoved() throws {
        let d = try parse { $0.version = 5; $0.wide = false; $0.plainTerminator = true }
        #expect(d.objects[0].name == "상자")
        #expect(d.settings.comment == "hello")
    }

    @Test func reportsEditLock() throws {
        #expect(try parse { $0.lock = 1 }.isEditLocked)
        #expect(try !parse().isEditLocked)
    }

    @Test func readsPaper() throws {
        let custom = try parse { $0.paper = 11; $0.landscape = true }.settings
        #expect((custom.paperWidth, custom.paperHeight) == (200, 300))
        let unknown = try parse { $0.paper = 77 }
        #expect(unknown.warnings == [.unknownPaperType(77)])
    }

    @Test func inflatesTextures() throws {
        let pixels: [UInt8] = (0..<12).map { $0 * 20 }
        let d = try parse { $0.texture = (2, 2, zlib(pixels)) }
        #expect(d.materials[0].texture == Texture(width: 2, height: 2, rgb: pixels))
        #expect(d.warnings == [])
    }

    @Test func damagedTextureIsAWarning() throws {
        let short = try parse { $0.texture = (2, 3, zlib([UInt8](repeating: 1, count: 12))) }
        #expect(short.materials[0].texture == nil)
        #expect(short.warnings == [.unreadableTexture(material: "종이")])
        let huge = try parse { $0.texture = (30000, 30000, zlib([1, 2, 3])) }
        #expect(huge.warnings == [.unreadableTexture(material: "종이")])
    }

    @Test func missingPatternStillShowsModel() throws {
        let d = try parse { $0.hasUnfolding = false }
        #expect(d.unfolding == nil)
        #expect(d.warnings == [.noUnfolding])
        #expect(d.objects[0].faces.count == 2)
    }

    @Test func danglingReferencesAreDroppedAndReported() throws {
        let face = try parse { $0.faceVertexOverride = 99 }
        #expect(face.objects[0].faces[0].corners.isEmpty)
        #expect(face.warnings.contains(.invalidFaces(1)))
        let line = try parse { $0.lineFaceOverride = 42 }
        #expect(line.warnings == [.invalidLines(1)])
    }

    @Test(arguments: [true, false])
    func readsSettingsFollowedByATransform(hasFlag: Bool) throws {
        let d = try parse { $0.transformTail = (hasFlag, ()) }
        #expect(d.warnings == [])
        #expect(d.settings.marginTop == 10)
        #expect(d.settings.comment == "hello")
    }

    @Test func damagedSettingsAreAWarning() throws {
        let d = try parse { $0.endMarker = 1 }
        #expect(d.warnings == [.unreadableSettings])
        #expect(d.unfolding?.parts.count == 1)
    }

    @Test func rejectsOtherFiles() throws {
        #expect(throws: PDOError.notPDO) { try PDOParser.parse(Data()) }
        #expect(throws: PDOError.notPDO) { try PDOParser.parse(Data("%PDF-1.7 not a pattern".utf8)) }
        #expect(throws: PDOError.unsupportedVersion(7)) { try parse { $0.version = 7 } }
    }

    /// Cutting the file anywhere must give an error, or a warning if only the settings are lost.
    @Test func truncationNeverLooksLikeSuccess() throws {
        var b = PDOBuilder()
        let whole = b.make()
        for length in 0..<whole.count {
            if let d = try? PDOParser.parse(whole.prefix(length)) {
                #expect(d.warnings.contains(.unreadableSettings), "cut at \(length)")
            }
        }
    }

    /// Any single damaged byte may change the result but must never crash.
    @Test func damagedBytesNeverCrash() throws {
        var b = PDOBuilder()
        let whole = b.make()
        for i in whole.indices {
            for value: UInt8 in [0x00, 0x7F, 0xFF] {
                var copy = whole
                copy[i] = value
                _ = try? PDOParser.parse(copy)
            }
        }
    }
}
