import Foundation

/// Reads big-endian values from a font, one after another.
///
/// Every read is checked against the end of the data. Fonts come from anywhere,
/// and the lengths and offsets inside them are only claims.
struct ByteReader {
    private let bytes: [UInt8]
    private(set) var offset: Int
    private let end: Int

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        offset = 0
        end = bytes.count
    }

    init(_ bytes: [UInt8], _ range: Range<Int>) throws {
        guard range.lowerBound >= 0, range.upperBound <= bytes.count else { throw TypefaceFailure.damaged }
        self.bytes = bytes
        offset = range.lowerBound
        end = range.upperBound
    }

    var remaining: Int { end - offset }

    private mutating func advance(_ count: Int) throws -> Int {
        guard count >= 0, count <= end - offset else { throw TypefaceFailure.damaged }
        defer { offset += count }
        return offset
    }

    mutating func u8() throws -> UInt8 {
        bytes[try advance(1)]
    }

    mutating func u16() throws -> UInt16 {
        let at = try advance(2)
        return UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1])
    }

    mutating func i16() throws -> Int16 {
        Int16(bitPattern: try u16())
    }

    mutating func u32() throws -> UInt32 {
        let at = try advance(4)
        return UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
    }

    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        let at = try advance(count)
        return bytes[at..<(at + count)]
    }

    // MARK: Variable-length numbers in WOFF2

    /// `UIntBase128`: seven bits per byte, five bytes at most, no leading zeros.
    mutating func base128() throws -> Int {
        var value: UInt32 = 0
        for index in 0..<5 {
            let byte = try u8()
            guard !(index == 0 && byte == 0x80), value & 0xFE00_0000 == 0 else { throw TypefaceFailure.damaged }
            value = value << 7 | UInt32(byte & 0x7F)
            if byte & 0x80 == 0 { return Int(value) }
        }
        throw TypefaceFailure.damaged
    }

    /// `255UInt16`: one byte for small values, up to three for the rest.
    mutating func short255() throws -> Int {
        switch try u8() {
        case 253: Int(try u16())
        case 255: Int(try u8()) + 253
        case 254: Int(try u8()) + 506
        case let small: Int(small)
        }
    }
}

// MARK: - Writing

extension [UInt8] {
    mutating func append(u16 value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xFF))
    }

    mutating func append(i16 value: Int16) {
        append(u16: UInt16(bitPattern: value))
    }

    mutating func append(u32 value: UInt32) {
        append(u16: UInt16(value >> 16))
        append(u16: UInt16(value & 0xFFFF))
    }

    mutating func append(base128 value: Int) {
        var shift = 28
        while shift > 0, value >> shift == 0 { shift -= 7 }
        while shift >= 0 {
            append(UInt8(value >> shift & 0x7F) | (shift > 0 ? 0x80 : 0))
            shift -= 7
        }
    }

    mutating func append(short255 value: Int) {
        switch value {
        case ..<253: append(UInt8(value))
        case ..<506: append(255); append(UInt8(value - 253))
        case ..<762: append(254); append(UInt8(value - 506))
        default:     append(253); append(u16: UInt16(value))
        }
    }

    mutating func padToFour() {
        while count % 4 != 0 { append(0) }
    }

    mutating func replace(u16 value: UInt16, at offset: Int) {
        self[offset] = UInt8(value >> 8)
        self[offset + 1] = UInt8(value & 0xFF)
    }

    mutating func replace(u32 value: UInt32, at offset: Int) {
        replace(u16: UInt16(value >> 16), at: offset)
        replace(u16: UInt16(value & 0xFFFF), at: offset + 2)
    }
}
