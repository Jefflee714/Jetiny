import Brotli
import CoreText
import Foundation
import Testing
@testable import Jetiny

/// The formats themselves: what goes in has to come out again, as judged by the
/// system's own font reader wherever possible.
struct FontTablesTests {

    // MARK: - Real fonts

    @Test("Every conversion keeps every glyph's shape and width", arguments: [FontSamples.trueType, FontSamples.cubic])
    func glyphsSurvive(source: URL) throws {
        let original = try FontSamples.bytes(source)
        let reference = try FontSamples.open(original)
        let (font, _) = try TypefaceConverter.read(original)

        for format in TypefaceFormat.allCases {
            let converted = try TypefaceConverter.encode(font, as: format)
            #expect(FontSamples.differences(reference, try FontSamples.open(converted)) == 0, "\(format)")

            // And back to a font that can be installed.
            let (restored, readAs) = try TypefaceConverter.read(converted)
            #expect(readAs == format)
            #expect(FontSamples.differences(reference, try FontSamples.open(restored.sfnt())) == 0, "\(format) and back")
        }
    }

    @Test("WOFF keeps every table byte for byte", arguments: [FontSamples.trueType, FontSamples.cubic])
    func woffIsLossless(source: URL) throws {
        let font = try FontTables(sfnt: try FontSamples.bytes(source))
        #expect(try FontTables(woff: try font.woff()) == font)
    }

    @Test("The web formats are smaller than the original")
    func webFormatsAreSmaller() throws {
        let original = try FontSamples.bytes(FontSamples.trueType)
        let font = try FontTables(sfnt: original)
        let woff = try TypefaceConverter.encode(font, as: .woff).count
        let woff2 = try TypefaceConverter.encode(font, as: .woff2).count
        #expect(woff < original.count * 7 / 10)
        #expect(woff2 < woff)
    }

    @Test("A TTF is written with correct checksums and a sorted directory")
    func checksums() throws {
        let bytes = try FontTables(sfnt: try FontSamples.bytes(FontSamples.trueType)).sfnt()
        #expect(FontTables.checksum(bytes) == 0xB1B0_AFBA, "what the whole file has to add up to")

        var reader = try ByteReader(bytes, 12..<bytes.count)
        var last = FontTag(value: 0)
        for _ in 0..<(Int(bytes[4]) << 8 | Int(bytes[5])) {
            let tag = FontTag(value: try reader.u32()), sum = try reader.u32()
            let offset = Int(try reader.u32()), length = Int(try reader.u32())
            #expect(last < tag)
            #expect(offset % 4 == 0)
            let table = FontTables.Table(tag: tag, data: Array(bytes[offset..<(offset + length)]))
            #expect(FontTables.directoryChecksum(table) == sum)
            last = tag
        }
    }

    // MARK: - Outlines

    @Test("Steps of every size and direction come back exactly")
    func everyStepSize() throws {
        // Each side of every limit at which the way a step is written changes.
        let sizes = [0, 1, 2, 63, 64, 65, 66, 255, 256, 257, 768, 769, 770, 1023, 1279, 1280, 1281, 4095, 4096, 4097, 12_000]
        var points = [FontSamples.Point(x: 0, y: 0)]
        for x in sizes {
            for y in sizes {
                for (signX, signY) in [(1, 1), (-1, 1), (1, -1), (-1, -1)] {
                    points.append(.init(x: signX * x, y: signY * y, onCurve: points.count % 3 != 0))
                    points.append(.init(x: 0, y: 0, onCurve: points.count % 5 != 0))
                }
            }
        }
        let font = FontSamples.font([FontSamples.glyph(points, instructions: Array(0..<200), overlaps: true)])
        let restored = try FontTables(woff2: try FontTables.woff2(try font.preparedForWOFF2()))
        let glyph = try #require(restored["glyf"])

        let result = FontSamples.points(glyph[...])
        #expect(result.points == points)
        #expect(result.overlaps, "overlapping strokes are drawn wrongly without this mark")
        #expect(Array(glyph[14..<214]) == Array(0..<200), "instructions")
        #expect(Array(glyph[..<10]) == Array(try #require(font["glyf"])[..<10]), "contour count and box")
    }

    @Test("Empty glyphs, unusual boxes and composite glyphs come back")
    func specialGlyphs() throws {
        let square = FontSamples.glyph([.init(x: 10, y: 0), .init(x: 500, y: 0), .init(x: 500, y: 700), .init(x: 10, y: 700)])
        var oddBox = square
        oddBox[3] = 99                                           // Not where the points begin.
        var composite: [UInt8] = [0xFF, 0xFF, 0, 10, 0, 0, 1, 244, 2, 188]
        composite += [0x01, 0x23, 0, 0, 0, 50, 0, 60]            // Words, offsets, more parts, instructions.
        composite += [0x00, 0x0A, 0, 1, 5, 6, 0x40, 0]           // Bytes, scaled.
        composite += [0, 3, 7, 8, 9]                             // Three bytes of instructions.
        let glyphs = [[], square, oddBox, composite, []]

        let restored = try FontTables(woff2: try FontTables.woff2(try FontSamples.font(glyphs).preparedForWOFF2()))
        let offsets = try FontSamples.offsets(restored), glyf = try #require(restored["glyf"])
        func glyph(_ index: Int) -> ArraySlice<UInt8> { glyf[offsets[index]..<offsets[index + 1]] }

        #expect(offsets.count == 6)
        #expect(glyph(0).isEmpty && glyph(4).isEmpty)
        #expect(FontSamples.points(glyph(1)).points == FontSamples.points(square[...]).points)
        #expect(Array(glyph(2).prefix(10)) == Array(oddBox.prefix(10)))
        #expect(Array(glyph(3).prefix(composite.count)) == composite)
    }

    @Test("Outlines that outgrow short offsets switch to long ones")
    func offsetsOutgrowTheirFormat() throws {
        // 18 bytes each and 20 once put back together: 129,600 bytes fit short
        // offsets, 144,000 do not.
        let dot: [UInt8] = [0, 1, 0, 9, 0, 9, 0, 9, 0, 9, 0, 0, 0, 0, 0x37, 9, 9, 0]
        let font = FontSamples.font(Array(repeating: dot, count: 7_200))
        #expect(font["glyf"]?.count == 129_600)

        let prepared = try font.preparedForWOFF2()
        // Said in the file as well, because other readers do not switch by themselves.
        let outlines = try #require(prepared.entries.first { $0.tag == "glyf" })
        let offsetTable = try #require(prepared.entries.first { $0.tag == "loca" })
        #expect(outlines.data[7] == 1)
        #expect(offsetTable.originalSize == 7_201 * 4)

        let restored = try FontTables(woff2: try FontTables.woff2(prepared))
        let offsets = try FontSamples.offsets(restored)
        #expect(offsets.count == 7_201)
        #expect(offsets.last == restored["glyf"]?.count)
        #expect(offsets.last! > 0x1FFFE)

        // Files made elsewhere may say "short" all the same.
        let careless = FontTables.Prepared(flavor: prepared.flavor, entries: prepared.entries.map { entry in
            var data = entry.data
            if entry.tag == "glyf" { data[7] = 0 }
            return .init(tag: entry.tag, originalSize: entry.originalSize, isTransformed: entry.isTransformed, data: data)
        })
        let rescued = try FontTables(woff2: try FontTables.woff2(careless))
        #expect(try FontSamples.offsets(rescued) == offsets)
    }

    // MARK: - WOFF2 made by others

    @Test("Side bearings left out of the file are worked out again")
    func transformedMetrics() throws {
        let glyphs = [10, -20, 300].map { x in
            FontSamples.glyph([.init(x: x, y: 0), .init(x: x + 100, y: 0), .init(x: x + 50, y: 80)])
        }
        var font = FontSamples.font(glyphs + [[]])
        var hhea = [UInt8](repeating: 0, count: 36)
        hhea.replace(u16: 2, at: 34)                             // The last two glyphs share a width.
        var metrics: [UInt8] = []
        for (width, bearing) in [(500, 10), (600, -20)] {
            metrics.append(u16: UInt16(width))
            metrics.append(i16: Int16(bearing))
        }
        metrics.append(i16: 300)
        metrics.append(i16: 0)
        font.tables += [.init(tag: "hhea", data: hhea), .init(tag: "hmtx", data: metrics)]

        // Written out here by hand, since this app does not leave them out itself.
        var stored: [UInt8] = [0x03]
        stored.append(u16: 500)
        stored.append(u16: 600)
        let entries = try font.preparedForWOFF2().entries
        let plain = try FontTables.woff2(.init(flavor: font.flavor, entries: entries))
        var directory: [UInt8] = [], body: [UInt8] = []
        let numbers: [FontTag: UInt8] = ["cmap": 0, "head": 1, "hhea": 2, "hmtx": 3, "maxp": 4, "glyf": 10, "loca": 11]
        for entry in entries {
            let data = entry.tag == "hmtx" ? stored : entry.data
            directory.append(try #require(numbers[entry.tag]) | (entry.tag == "hmtx" ? 0x40 : 0))
            directory.append(base128: entry.originalSize)
            if entry.isTransformed || entry.tag == "hmtx" { directory.append(base128: data.count) }
            body += data
        }
        let packed = try #require(Brotli.compress(body))
        var file = Array(plain[..<48])
        file.replace(u32: UInt32(packed.count), at: 20)
        file += directory + packed
        file.padToFour()
        file.replace(u32: UInt32(file.count), at: 8)

        #expect(try FontTables(woff2: file)["hmtx"] == metrics)
    }

    // MARK: - Numbers

    @Test("Variable-length numbers come back, and malformed ones are refused")
    func variableLengthNumbers() throws {
        for value in [0, 1, 252, 253, 505, 506, 508, 758, 761, 762, 1000, 65_535] {
            var bytes: [UInt8] = []
            bytes.append(short255: value)
            var reader = ByteReader(bytes)
            #expect(try reader.short255() == value)
            #expect(reader.remaining == 0)
        }
        for value in [0, 1, 127, 128, 16_383, 16_384, 2_097_151, 2_097_152, 268_435_455, 268_435_456, 4_294_967_295] {
            var bytes: [UInt8] = []
            bytes.append(base128: value)
            var reader = ByteReader(bytes)
            #expect(try reader.base128() == value)
            #expect(reader.remaining == 0)
        }
        for bad: [UInt8] in [[0x80, 0x01], [0xFF, 0xFF, 0xFF, 0xFF, 0x7F], [0x81, 0x80, 0x80, 0x80, 0x80, 0x00], [0x81]] {
            #expect(throws: TypefaceFailure.damaged) {
                var reader = ByteReader(bad)
                _ = try reader.base128()
            }
        }
    }

    // MARK: - Damaged fonts

    @Test("Whatever is wrong with a file, reading it ends in an error, never a crash")
    func damagedFonts() throws {
        let font = try FontTables(sfnt: try FontSamples.bytes(
            URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/NotoSansLycian-Regular.ttf")
        ))
        let files = try TypefaceFormat.allCases.map { try TypefaceConverter.encode(font, as: $0) }
        var state: UInt64 = 7
        func random(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        var refused = 0
        for file in files {
            for length in stride(from: 0, to: file.count - 4, by: 37) {
                #expect(throws: TypefaceFailure.self) { _ = try TypefaceConverter.read(Array(file[..<length])) }
            }
            for _ in 0..<300 {
                var broken = file
                for _ in 0...random(4) { broken[random(min(broken.count, 500))] = [0, 0x7F, 0x80, 0xFF][random(4)] }
                if (try? TypefaceConverter.read(broken)) == nil { refused += 1 }
            }
        }
        #expect(refused > 300)
    }

    /// One contour of `count` points that all lie on the same spot, 256 of them in
    /// two bytes.
    private static func repeatingGlyph(points count: Int) -> [UInt8] {
        var glyph: [UInt8] = []
        glyph.append(i16: 1)
        glyph += [UInt8](repeating: 0, count: 8)
        glyph.append(u16: UInt16(count - 1))
        glyph.append(u16: 0)
        for start in stride(from: 0, to: count, by: 256) { glyph += [0x39, UInt8(min(count - start, 256) - 1)] }
        return glyph
    }

    @Test("A contour with more points than the format can say is refused when converting", arguments: TypefaceFormat.allCases)
    func contourWithTooManyPoints(format: TypefaceFormat) throws {
        // Reading such a font finds nothing wrong with it.
        let (most, _) = try TypefaceConverter.read(FontSamples.font([Self.repeatingGlyph(points: 0xFFFF)]).sfnt())
        #expect(throws: Never.self) { _ = try TypefaceConverter.encode(most, as: format) }

        let (oneMore, _) = try TypefaceConverter.read(FontSamples.font([Self.repeatingGlyph(points: 0x10000)]).sfnt())
        #expect(throws: TypefaceFailure.damaged) { _ = try TypefaceConverter.encode(oneMore, as: format) }
    }

    @Test("Points that repeat cannot blow a small font up without limit")
    func repeatedPoints() throws {
        let font = FontSamples.font(Array(repeating: Self.repeatingGlyph(points: 0xFFFF), count: 10))
        let glyf = try #require(font["glyf"]), loca = try #require(font["loca"])
        func size(limit: Int) throws -> Int {
            try OutlineTransform.apply(
                glyf: glyf, loca: loca, glyphCount: 10, longOffsets: false, declaringLongOffsets: false, maxSize: limit
            ).count
        }
        #expect(glyf.count < 6_000)
        #expect(try size(limit: 2_000_000) > 1_300_000)
        #expect(throws: TypefaceFailure.tooLarge) { _ = try size(limit: 1_000_000) }
    }

    @Test("Tables that add up to too much are refused before any of them is copied")
    func overlappingTables() throws {
        let size = 1 << 20, count = 300
        var file: [UInt8] = []
        file.append(u32: 0x0001_0000)
        file.append(u16: UInt16(count + 1))
        file += [UInt8](repeating: 0, count: 6)
        for index in 0..<count {
            file.append(u32: UInt32(0x4100_0000 + index))
            file.append(u32: 0)
            file.append(u32: 4)
            file.append(u32: UInt32(size - 4))
        }
        // The last one lies outside the file, which only copying would run into.
        for value: UInt32 in [0x4200_0000, 0, UInt32(size), 4] { file.append(u32: value) }
        file += [UInt8](repeating: 1, count: size - file.count)
        #expect(throws: TypefaceFailure.tooLarge) { _ = try TypefaceConverter.read(file) }
    }
}
