import Foundation
import zlib

// MARK: - WOFF (version 1): every table packed on its own with zlib

extension FontTables {
    init(woff bytes: [UInt8]) throws {
        var reader = ByteReader(bytes)
        _ = try reader.u32()
        flavor = FontTag(value: try reader.u32())
        guard Int(try reader.u32()) <= bytes.count else { throw TypefaceFailure.damaged }
        let count = Int(try reader.u16())
        guard Self.tableCounts.contains(count) else { throw TypefaceFailure.damaged }
        _ = try reader.take(30)
        guard flavor != "ttcf" else { throw TypefaceFailure.collection }

        var entries: [(tag: FontTag, offset: Int, packed: Int, size: Int)] = []
        for _ in 0..<count {
            let tag = FontTag(value: try reader.u32())
            entries.append((tag, Int(try reader.u32()), Int(try reader.u32()), Int(try reader.u32())))
            _ = try reader.u32()
        }
        guard entries.reduce(0, { $0 + $1.size }) <= Self.maxSize else { throw TypefaceFailure.tooLarge }

        tables = try entries.sorted { $0.offset < $1.offset }.map { entry in
            guard entry.packed <= entry.size else { throw TypefaceFailure.damaged }
            var content = try ByteReader(bytes, entry.offset..<(entry.offset + entry.packed))
            let packed = try content.take(entry.packed)
            // A table that would not have got smaller is stored as it is.
            guard entry.packed < entry.size else { return Table(tag: entry.tag, data: Array(packed)) }
            guard let data = Self.inflate(packed, size: entry.size) else { throw TypefaceFailure.damaged }
            return Table(tag: entry.tag, data: data)
        }
    }

    func woff() throws -> [UInt8] {
        let directorySize = 44 + 20 * tables.count
        var body: [UInt8] = []
        var entries: [(tag: FontTag, offset: Int, packed: Int, size: Int, checksum: UInt32)] = []
        for table in tables {
            if Task.isCancelled { throw TypefaceFailure.cancelled }
            let packed = Self.deflate(table.data).flatMap { $0.count < table.data.count ? $0 : nil } ?? table.data
            entries.append((
                table.tag, directorySize + body.count, packed.count, table.data.count, Self.directoryChecksum(table)
            ))
            body += packed
            body.padToFour()
        }

        var out: [UInt8] = []
        out.reserveCapacity(directorySize + body.count)
        out.append(u32: FontTag("wOFF").value)
        out.append(u32: flavor.value)
        out.append(u32: UInt32(directorySize + body.count))
        out.append(u16: UInt16(tables.count))
        out.append(u16: 0)
        out.append(u32: UInt32(unpackedSize))
        out.append(u32: 0x0001_0000)                            // Version of this font file; no meaning.
        out += [UInt8](repeating: 0, count: 20)                 // No metadata, no private data.
        for entry in entries.sorted(by: { $0.tag < $1.tag }) {
            out.append(u32: entry.tag.value)
            out.append(u32: UInt32(entry.offset))
            out.append(u32: UInt32(entry.packed))
            out.append(u32: UInt32(entry.size))
            out.append(u32: entry.checksum)
        }
        return out + body
    }

    private static func deflate(_ data: [UInt8]) -> [UInt8]? {
        var length = compressBound(uLong(data.count))
        var succeeded = false
        let packed = [UInt8](unsafeUninitializedCapacity: Int(length)) { buffer, count in
            // 9 is the smallest output zlib can give.
            succeeded = compress2(buffer.baseAddress, &length, data, uLong(data.count), 9) == Z_OK
            count = succeeded ? Int(length) : 0
        }
        return succeeded ? packed : nil
    }

    private static func inflate(_ packed: ArraySlice<UInt8>, size: Int) -> [UInt8]? {
        var length = uLongf(size)
        var succeeded = false
        let data = [UInt8](unsafeUninitializedCapacity: size) { buffer, count in
            succeeded = packed.withUnsafeBufferPointer {
                uncompress(buffer.baseAddress, &length, $0.baseAddress, uLong($0.count)) == Z_OK
            }
            count = succeeded ? Int(length) : 0
        }
        return succeeded && data.count == size ? data : nil
    }
}
