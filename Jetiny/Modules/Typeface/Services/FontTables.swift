import Foundation

/// The four characters naming a table, or the kind of a font.
struct FontTag: Hashable, Comparable, ExpressibleByStringLiteral, Sendable {
    let value: UInt32

    init(value: UInt32) {
        self.value = value
    }

    init(stringLiteral text: StaticString) {
        precondition(text.utf8CodeUnitCount == 4)
        value = text.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } }
    }

    static func < (a: FontTag, b: FontTag) -> Bool { a.value < b.value }
}

/// A font taken out of its container: what TTF, OTF, WOFF and WOFF2 have in
/// common, and what converting between them goes through.
struct FontTables: Equatable {
    struct Table: Equatable {
        let tag: FontTag
        var data: [UInt8]
    }

    /// `OTTO` for cubic outlines (OTF); anything else is TrueType.
    var flavor: FontTag
    /// In the order they are stored.
    var tables: [Table]

    /// Beyond this a file is not a font anyone puts on a web page, and the size a
    /// file claims to unpack to is not to be believed.
    static let maxSize = 256 * 1024 * 1024

    /// The header of a TTF cannot describe more. Real fonts have a few dozen at most.
    static let tableCounts = 1...4095

    subscript(tag: FontTag) -> [UInt8]? {
        tables.first { $0.tag == tag }?.data
    }

    mutating func replace(_ tag: FontTag, with data: [UInt8]) {
        if let index = tables.firstIndex(where: { $0.tag == tag }) { tables[index].data = data }
    }

    var hasCubicOutlines: Bool { flavor == "OTTO" }

    /// The least a font needs for anything to be drawn with it.
    func requireEssentials() throws {
        guard let head = self["head"], head.count >= 54,
              let maxp = self["maxp"], maxp.count >= 6,
              let cmap = self["cmap"], cmap.count >= 4,
              (self["glyf"] == nil) == (self["loca"] == nil),
              Set(tables.map(\.tag)).count == tables.count
        else { throw TypefaceFailure.damaged }
    }

    static func checksum(_ data: some Collection<UInt8>) -> UInt32 {
        var sum: UInt32 = 0, word: UInt32 = 0, filled = 0
        for byte in data {
            word = word << 8 | UInt32(byte)
            filled += 1
            if filled == 4 { sum &+= word; word = 0; filled = 0 }
        }
        if filled > 0 { sum &+= word << (8 * UInt32(4 - filled)) }
        return sum
    }

    /// The checksum a table directory lists. The one for `head` is worked out as if
    /// the checksum of the whole file, which is stored in it, were zero.
    static func directoryChecksum(_ table: Table) -> UInt32 {
        guard table.tag == "head", table.data.count >= 12 else { return checksum(table.data) }
        var head = table.data
        head.replace(u32: 0, at: 8)
        return checksum(head)
    }

    /// Size as a TTF or OTF file.
    var unpackedSize: Int {
        tables.reduce(12 + 16 * tables.count) { $0 + ($1.data.count + 3) & ~3 }
    }
}

// MARK: - TTF and OTF

extension FontTables {
    init(sfnt bytes: [UInt8]) throws {
        var reader = ByteReader(bytes)
        flavor = FontTag(value: try reader.u32())
        let count = Int(try reader.u16())
        guard Self.tableCounts.contains(count) else { throw TypefaceFailure.damaged }
        _ = try reader.take(6)

        var entries: [(tag: FontTag, offset: Int, length: Int)] = []
        for _ in 0..<count {
            let tag = FontTag(value: try reader.u32())
            _ = try reader.u32()
            entries.append((tag, Int(try reader.u32()), Int(try reader.u32())))
        }
        // Tables may share bytes, but not so many times over that a small file
        // turns into a huge one. To be found out before copying any of them.
        let size = entries.reduce(12 + 16 * count) { $0 + ($1.length + 3) & ~3 }
        guard size <= Self.maxSize else { throw TypefaceFailure.tooLarge }

        tables = try entries.sorted { $0.offset < $1.offset }.map { entry in
            var content = try ByteReader(bytes, entry.offset..<max(entry.offset, entry.offset + entry.length))
            return Table(tag: entry.tag, data: Array(try content.take(entry.length)))
        }
    }

    func sfnt() -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(unpackedSize)

        let power = tables.count.bitWidth - 1 - tables.count.leadingZeroBitCount
        out.append(u32: flavor.value)
        out.append(u16: UInt16(tables.count))
        out.append(u16: UInt16(16 << power))
        out.append(u16: UInt16(power))
        out.append(u16: UInt16(16 * (tables.count - (1 << power))))

        var offset = 12 + 16 * tables.count
        let entries = tables.map { table in
            defer { offset += (table.data.count + 3) & ~3 }
            return (table: table, offset: offset)
        }
        // The directory is sorted by name, whatever order the tables are stored in.
        for entry in entries.sorted(by: { $0.table.tag < $1.table.tag }) {
            out.append(u32: entry.table.tag.value)
            out.append(u32: Self.directoryChecksum(entry.table))
            out.append(u32: UInt32(entry.offset))
            out.append(u32: UInt32(entry.table.data.count))
        }

        for entry in entries {
            out += entry.table.data
            out.padToFour()
        }
        if let head = entries.first(where: { $0.table.tag == "head" }), head.table.data.count >= 12 {
            out.replace(u32: 0, at: head.offset + 8)
            out.replace(u32: 0xB1B0_AFBA &- Self.checksum(out), at: head.offset + 8)
        }
        return out
    }
}
