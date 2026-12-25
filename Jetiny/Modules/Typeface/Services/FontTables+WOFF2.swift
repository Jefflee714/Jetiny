import Brotli
import Foundation

// MARK: - WOFF2: the outlines rearranged, then everything packed together with Brotli

extension FontTables {

    /// Tables named by a number instead of four characters. The order is part of the format.
    private static let knownTags: [FontTag] = [
        "cmap", "head", "hhea", "hmtx", "maxp", "name", "OS/2", "post", "cvt ", "fpgm", "glyf", "loca", "prep",
        "CFF ", "VORG", "EBDT", "EBLC", "gasp", "hdmx", "kern", "LTSH", "PCLT", "VDMX", "vhea", "vmtx", "BASE",
        "GDEF", "GPOS", "GSUB", "EBSC", "JSTF", "MATH", "CBDT", "CBLC", "COLR", "CPAL", "SVG ", "sbix", "acnt",
        "avar", "bdat", "bloc", "bsln", "cvar", "fdsc", "feat", "fmtx", "fvar", "gvar", "hsty", "just", "lcar",
        "mort", "morx", "opbd", "prop", "trak", "Zapf", "Silf", "Glat", "Gloc", "Feat", "Sill",
    ]
    private static let unknownTag = 63

    private var glyphCount: Int {
        get throws {
            guard let maxp = self["maxp"], maxp.count >= 6 else { throw TypefaceFailure.damaged }
            return Int(maxp[4]) << 8 | Int(maxp[5])
        }
    }

    private var usesLongOffsets: Bool {
        get throws {
            guard let head = self["head"], head.count >= 54, head[50] == 0, head[51] <= 1 else {
                throw TypefaceFailure.damaged
            }
            return head[51] == 1
        }
    }

    /// How `loca` is to be written when the font is unpacked again. Short offsets
    /// reach 128 KB, and a font just below that no longer fits once its outlines
    /// have been put back together, which takes a little more room; readers do not
    /// notice and the last glyphs break. Long offsets cost nothing here, as `loca`
    /// itself is not stored, so there is no need to cut it close.
    private var needsLongOffsets: Bool {
        get throws { try usesLongOffsets || (self["glyf"]?.count ?? 0) > 0xFFFF }
    }

    // MARK: Writing

    /// What gets packed: the font as this format stores it. Two fonts with equal
    /// `Prepared` values are the same font.
    struct Prepared: Equatable {
        struct Entry: Equatable {
            let tag: FontTag
            /// Size of the table once unpacked. Not compared: it depends on how the
            /// outlines happened to be written.
            let originalSize: Int
            let isTransformed: Bool
            let data: [UInt8]

            static func == (a: Entry, b: Entry) -> Bool {
                a.tag == b.tag && a.isTransformed == b.isTransformed && a.comparable == b.comparable
            }

            /// Without the note on how `loca` is written, which `head` and the
            /// outlines both carry. It depends on the size of the outlines, and that
            /// on how they happened to be written.
            private var comparable: [UInt8] {
                var data = data
                switch tag {
                case "head" where data.count >= 54: data.replace(u16: 0, at: 50)
                case "glyf" where isTransformed && data.count >= 8: data.replace(u16: 0, at: 6)
                default: break
                }
                return data
            }
        }

        let flavor: FontTag
        let entries: [Entry]
    }

    func preparedForWOFF2() throws -> Prepared {
        // A signature covers the exact bytes of the original file, so it cannot
        // survive; the format says to leave it out.
        var sorted = tables.filter { $0.tag != "DSIG" }.sorted { $0.tag < $1.tag }
        if let loca = sorted.firstIndex(where: { $0.tag == "loca" }) {
            // Always right behind the outlines it belongs to.
            let table = sorted.remove(at: loca)
            guard let glyf = sorted.firstIndex(where: { $0.tag == "glyf" }) else { throw TypefaceFailure.damaged }
            sorted.insert(table, at: glyf + 1)
        }

        let entries = try sorted.map { table -> Prepared.Entry in
            var data = table.data
            var originalSize = table.data.count
            switch table.tag {
            case "glyf":
                guard let loca = self["loca"] else { throw TypefaceFailure.damaged }
                data = try OutlineTransform.apply(
                    glyf: table.data, loca: loca, glyphCount: glyphCount,
                    longOffsets: usesLongOffsets, declaringLongOffsets: needsLongOffsets
                )
            case "loca":
                data = []
                // Readers check this against the number of glyphs.
                originalSize = try (glyphCount + 1) * (needsLongOffsets ? 4 : 2)
            case "head":
                guard data.count >= 54 else { throw TypefaceFailure.damaged }
                // Bit 11 says the font has been through this, as the format requires.
                // The checksum of the whole file no longer applies; readers work it
                // out again.
                data[16] |= 0x08
                data.replace(u32: 0, at: 8)
                if try self["glyf"] != nil && needsLongOffsets { data.replace(u16: 1, at: 50) }
            default:
                break
            }
            return Prepared.Entry(
                tag: table.tag, originalSize: originalSize,
                isTransformed: table.tag == "glyf" || table.tag == "loca", data: data
            )
        }
        return Prepared(flavor: flavor, entries: entries)
    }

    static func woff2(_ prepared: Prepared, onProgress: (Double) -> Bool = { _ in true }) throws -> [UInt8] {
        var directory: [UInt8] = [], body: [UInt8] = []
        body.reserveCapacity(prepared.entries.reduce(0) { $0 + $1.data.count })
        for entry in prepared.entries {
            // For the outlines, version 0 is the transformation; for every other
            // table it is "as is".
            let known = knownTags.firstIndex(of: entry.tag)
            directory.append(UInt8(known ?? unknownTag))
            if known == nil { directory.append(u32: entry.tag.value) }
            directory.append(base128: entry.originalSize)
            if entry.isTransformed { directory.append(base128: entry.data.count) }
            body += entry.data
        }

        guard let packed = Brotli.compress(body, onProgress: onProgress) else {
            throw Task.isCancelled ? TypefaceFailure.cancelled : TypefaceFailure.cannotEncode
        }

        let unpacked = prepared.entries.reduce(12 + 16 * prepared.entries.count) { $0 + ($1.originalSize + 3) & ~3 }
        let length = (48 + directory.count + packed.count + 3) & ~3
        var out: [UInt8] = []
        out.reserveCapacity(length)
        out.append(u32: FontTag("wOF2").value)
        out.append(u32: prepared.flavor.value)
        out.append(u32: UInt32(length))
        out.append(u16: UInt16(prepared.entries.count))
        out.append(u16: 0)
        out.append(u32: UInt32(unpacked))
        out.append(u32: UInt32(packed.count))
        out.append(u32: 0x0001_0000)                            // Version of this font file; no meaning.
        out += [UInt8](repeating: 0, count: 20)                 // No metadata, no private data.
        out += directory
        out += packed
        out.padToFour()
        return out
    }

    // MARK: Reading

    init(woff2 bytes: [UInt8]) throws {
        var reader = ByteReader(bytes)
        _ = try reader.u32()
        flavor = FontTag(value: try reader.u32())
        guard flavor != "ttcf" else { throw TypefaceFailure.collection }
        guard Int(try reader.u32()) <= bytes.count else { throw TypefaceFailure.damaged }
        let count = Int(try reader.u16())
        guard Self.tableCounts.contains(count) else { throw TypefaceFailure.damaged }
        _ = try reader.take(6)
        let packedSize = Int(try reader.u32())
        _ = try reader.take(24)

        var entries: [(tag: FontTag, version: UInt8, size: Int, storedSize: Int)] = []
        for _ in 0..<count {
            let flags = try reader.u8()
            let index = Int(flags & 0x3F)
            let tag = index == Self.unknownTag ? FontTag(value: try reader.u32()) : Self.knownTags[index]
            let version = flags >> 6
            let size = try reader.base128()
            let isTransformed = tag == "glyf" || tag == "loca" ? version != 3 : version != 0
            let storedSize = isTransformed ? try reader.base128() : size
            entries.append((tag, version, size, storedSize))
        }
        let total = entries.reduce(0) { $0 + $1.storedSize }
        guard total <= Self.maxSize else { throw TypefaceFailure.tooLarge }
        guard let body = Brotli.decompress(try reader.take(packedSize), size: total) else {
            throw TypefaceFailure.damaged
        }

        var content = ByteReader(body)
        tables = try entries.map { Table(tag: $0.tag, data: Array(try content.take($0.storedSize))) }

        func isTransformed(_ tag: FontTag) throws -> Bool {
            guard let entry = entries.first(where: { $0.tag == tag }) else { return false }
            let untouched: UInt8 = tag == "glyf" || tag == "loca" ? 3 : 0
            if entry.version == untouched { return false }
            // The one transformation each of them has.
            guard entry.version == (untouched == 3 ? 0 : 1) else { throw TypefaceFailure.damaged }
            return true
        }

        for entry in entries where entry.version != 0 && entry.tag != "glyf" && entry.tag != "loca" {
            guard entry.tag == "hmtx" else { throw TypefaceFailure.damaged }
        }
        var leftEdges: [Int16]?
        let glyfIsTransformed = try isTransformed("glyf")
        guard glyfIsTransformed == (try isTransformed("loca")) else { throw TypefaceFailure.damaged }
        if glyfIsTransformed {
            guard let data = self["glyf"], self["loca"]?.isEmpty == true else { throw TypefaceFailure.damaged }
            let outlines = try OutlineTransform.reverse(data, glyphCount: glyphCount)
            replace("glyf", with: outlines.glyf)
            replace("loca", with: outlines.loca)
            guard var head = self["head"], head.count >= 54 else { throw TypefaceFailure.damaged }
            head.replace(u16: outlines.longOffsets ? 1 : 0, at: 50)
            replace("head", with: head)
            leftEdges = outlines.leftEdges
        }
        if try isTransformed("hmtx") {
            guard let leftEdges, let data = self["hmtx"] else { throw TypefaceFailure.damaged }
            replace("hmtx", with: try restoredMetrics(data, leftEdges: leftEdges))
        }
    }

    /// `hmtx` stored without the side bearings that equal the glyph's left edge.
    private func restoredMetrics(_ data: [UInt8], leftEdges: [Int16]) throws -> [UInt8] {
        guard let hhea = self["hhea"], hhea.count >= 36 else { throw TypefaceFailure.damaged }
        let fullCount = Int(hhea[34]) << 8 | Int(hhea[35])
        guard fullCount > 0, fullCount <= leftEdges.count else { throw TypefaceFailure.damaged }

        var reader = ByteReader(data)
        let flags = try reader.u8()
        guard flags & 0x03 != 0, flags & 0xFC == 0 else { throw TypefaceFailure.damaged }
        var widths: [UInt16] = []
        for _ in 0..<fullCount { widths.append(try reader.u16()) }
        var out: [UInt8] = []
        for glyph in 0..<fullCount {
            out.append(u16: widths[glyph])
            out.append(i16: flags & 0x01 != 0 ? leftEdges[glyph] : try reader.i16())
        }
        for glyph in fullCount..<leftEdges.count {
            out.append(i16: flags & 0x02 != 0 ? leftEdges[glyph] : try reader.i16())
        }
        return out
    }
}
