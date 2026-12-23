import Compression
import Foundation
import PDOGuide
import PDORender
import Testing
@testable import PDOKit

private func zlib(_ bytes: [UInt8]) -> [UInt8] {
    var buffer = [UInt8](repeating: 0, count: bytes.count + 1024)
    let n = compression_encode_buffer(&buffer, buffer.count, bytes, bytes.count, nil, COMPRESSION_ZLIB)
    var (a, b): (UInt32, UInt32) = (1, 0)
    for x in bytes { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
    return [0x78, 0x9C] + buffer[..<n] + withUnsafeBytes(of: (b << 16 | a).bigEndian, Array.init)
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
        #expect(d.materials[0].texture == Texture(width: 2, height: 2, rgb: Data(pixels)))
        #expect(d.warnings == [])
    }

    @Test func damagedTextureIsAWarning() throws {
        let short = try parse { $0.texture = (2, 3, zlib([UInt8](repeating: 1, count: 12))) }
        #expect(short.materials[0].texture == nil)
        #expect(short.warnings == [.unreadableTexture(material: "종이")])
        let huge = try parse { $0.texture = (30000, 30000, zlib([1, 2, 3])) }
        #expect(huge.warnings == [.unreadableTexture(material: "종이")])
    }

    /// A picture that unpacks to the right size but with wrong bytes must not pass for the original.
    @Test func damagedPixelsAreNoticed() throws {
        var packed = zlib([UInt8](repeating: 7, count: 12))
        packed[packed.count - 1] ^= 1
        #expect(try parse { $0.texture = (2, 2, packed) }.warnings == [.unreadableTexture(material: "종이")])
    }

    /// Many small pictures that each unpack to a huge one.
    @Test func picturesShareOneMemoryBudget() throws {
        var budget = 100, r = BinaryReader(Data()), used = 0
        for _ in 0..<5 {
            let packed = zlib([UInt8](repeating: 7, count: 48))
            var d = Data()
            for v in [4, 4, packed.count] { withUnsafeBytes(of: Int32(v).littleEndian) { d += $0 } }
            r = BinaryReader(d + packed)
            if try PDOParser.texture(&r, &budget) != nil { used += 1 }
            #expect(r.remaining == 0) // skipped ones are still read past
        }
        #expect(used == 2)
    }

    @Test(arguments: [("ja-JP", "us-ascii", 932, "はこ"), ("de-DE", "us-ascii", 1252, "Flügel"), ("ru-RU", "us-ascii", 1251, "Крыло"),
                      ("zh-TW", "us-ascii", 950, "機翼"), ("zh-CN", "us-ascii", 936, "机翼"), ("en-US", "949", 949, "날개")])
    func readsTextInTheFilesLanguage(locale: String, page: String, codePage: Int, name: String) throws {
        var b = PDOBuilder()
        (b.version, b.wide, b.locale, b.codePageName, b.codePage) = (5, false, locale, page, UInt32(codePage))
        b.objectName = name
        (b.textLines, b.materialName) = ([name], name)
        let d = try PDOParser.parse(b.make())
        #expect(d.objects[0].name == name)
        #expect(d.warnings == [])
    }

    /// English says nothing about the names in the file, so the reader has to say that it guessed.
    @Test func guessedLanguageIsReported() throws {
        var b = PDOBuilder()
        (b.version, b.wide, b.locale, b.codePage, b.objectName) = (5, false, "en-US", 932, "はこ")
        (b.textLines, b.materialName) = (["x"], "paper")
        let d = try PDOParser.parse(b.make())
        #expect(d.objects[0].name == "はこ")
        #expect(d.warnings == [.guessedTextEncoding])
        b.objectName = "box"
        #expect(try PDOParser.parse(b.make()).warnings == []) // nothing to guess
    }

    @Test func unknownLineStylesAreReported() throws {
        let d = try parse { $0.lineStyles = [1, 5, 9] }
        #expect(d.settings.mountainStyle == .none)
        #expect(d.warnings == [.unknownLineStyles(2)])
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
        let edge = try parse { $0.edgeVertexOverride = 99 }
        #expect(edge.warnings == [.invalidEdges(1)])
        #expect(edge.objects[0].edges.count == 2)
    }

    /// A line naming a face of another part would be drawn there, far from its own part.
    @Test func linesOfOtherPartsAreDropped() throws {
        let d = try parse { $0.partOfQuad = [0, 1]; $0.lineFaceOverride = 1 }
        #expect(d.warnings == [.invalidLines(1)])
    }

    @Test(arguments: [Double.nan, .infinity])
    func facesWithoutRealCoordinatesAreDropped(value: Double) throws {
        for corner in [(value, 0.0), (0.0, value)] {
            let d = try parse { $0.cornerOverride = corner }
            #expect(d.objects[0].faces[0].corners.isEmpty)
            #expect(d.warnings.contains(.invalidFaces(1)))
        }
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

    /// Any single damaged byte may change the result but must never crash, neither while reading nor
    /// when the pattern is laid out, planned and drawn.
    @Test func damagedBytesNeverCrash() throws {
        var b = PDOBuilder()
        (b.quads, b.partOfQuad) = (3, [0, 0, 1])
        b.texture = (2, 2, zlib((0..<12).map { $0 * 20 }))
        let whole = b.make()
        DispatchQueue.concurrentPerform(iterations: whole.count) { i in
            for value: UInt8 in [0x00, 0x7F, 0xFF] where whole[i] != value {
                var copy = whole
                copy[i] = value
                guard let p = try? LoadedPattern(copy) else { continue }
                #expect(p.layout.pages.count <= 2000)
                _ = PDFExporter.data(renderer: p.renderer, layout: p.layout, pages: Array(p.layout.pages.prefix(3)))
                for step in p.plan.steps { _ = AssemblyMarks.pattern(step, geometry: p.geometry) }
            }
        }
    }
}
