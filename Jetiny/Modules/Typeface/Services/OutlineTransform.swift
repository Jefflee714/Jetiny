import Foundation

/// The rearrangement of TrueType outlines that makes WOFF2 small.
///
/// The `glyf` table is taken apart into seven streams of like values (contour
/// counts, point counts, flags, coordinates…), which pack far better than the
/// original mix. `loca`, the list of where each glyph starts, is left out
/// altogether and worked out again when reading.
///
/// The way back does not give the same bytes — flags and coordinates can be
/// written in more than one way — but the same points, instructions and boxes.
enum OutlineTransform {

    private enum PointFlag {
        static let onCurve: UInt8 = 0x01
        static let shortX: UInt8 = 0x02, shortY: UInt8 = 0x04
        static let repeats: UInt8 = 0x08
        /// For a short coordinate: it is positive. Otherwise: it did not change.
        static let sameX: UInt8 = 0x10, sameY: UInt8 = 0x20
        static let overlaps: UInt8 = 0x40
    }

    private enum PartFlag {
        static let words: UInt16 = 0x0001, scale: UInt16 = 0x0008, more: UInt16 = 0x0020
        static let scaleXY: UInt16 = 0x0040, matrix: UInt16 = 0x0080, instructions: UInt16 = 0x0100
    }

    private static func bitmapSize(_ glyphs: Int) -> Int { (glyphs + 31) / 32 * 4 }

    // MARK: - Taking apart

    /// `longOffsets` is how `loca` is written now, `declaringLongOffsets` how
    /// whoever reads the result is to write it.
    static func apply(
        glyf: [UInt8], loca: [UInt8], glyphCount: Int, longOffsets: Bool, declaringLongOffsets: Bool,
        maxSize: Int = FontTables.maxSize
    ) throws -> [UInt8] {
        var offsets = ByteReader(loca)
        var starts: [Int] = []
        starts.reserveCapacity(glyphCount + 1)
        for _ in 0...glyphCount {
            starts.append(longOffsets ? Int(try offsets.u32()) : 2 * Int(try offsets.u16()))
        }

        var contours: [UInt8] = [], points: [UInt8] = [], flags: [UInt8] = [], coordinates: [UInt8] = []
        var parts: [UInt8] = [], boxes: [UInt8] = [], instructions: [UInt8] = []
        var hasBox = [UInt8](repeating: 0, count: bitmapSize(glyphCount))
        var overlaps = [UInt8](repeating: 0, count: (glyphCount + 7) / 8)
        var anyOverlap = false

        for glyph in 0..<glyphCount {
            guard starts[glyph] <= starts[glyph + 1] else { throw TypefaceFailure.damaged }
            guard starts[glyph] < starts[glyph + 1] else {
                contours.append(u16: 0)
                continue
            }
            var reader = try ByteReader(glyf, starts[glyph]..<starts[glyph + 1])
            let contourCount = Int(try reader.i16())
            let box = try reader.take(8)
            let bit = UInt8(0x80) >> UInt8(glyph & 7)

            if contourCount < 0 {
                contours.append(i16: -1)
                hasBox[glyph >> 3] |= bit
                boxes += box
                if try copyParts(from: &reader, to: &parts) {
                    let length = Int(try reader.u16())
                    coordinates.append(short255: length)
                    instructions += try reader.take(length)
                }
                continue
            }
            contours.append(i16: Int16(contourCount))
            guard contourCount > 0 else { continue }

            var pointCount = 0
            for _ in 0..<contourCount {
                let next = Int(try reader.u16()) + 1
                // The format has no way to write a contour of 65,536 points.
                guard next >= pointCount, next - pointCount <= 0xFFFF else { throw TypefaceFailure.damaged }
                points.append(short255: next - pointCount)
                pointCount = next
            }
            let instructionLength = Int(try reader.u16())
            let code = try reader.take(instructionLength)

            let outline = try readOutline(&reader, pointCount: pointCount)
            if let first = outline.flags.first, first & PointFlag.overlaps != 0 {
                overlaps[glyph >> 3] |= bit
                anyOverlap = true
            }
            for index in 0..<pointCount {
                appendStep(
                    dx: outline.dx[index], dy: outline.dy[index],
                    onCurve: outline.flags[index] & PointFlag.onCurve != 0, flags: &flags, coordinates: &coordinates
                )
            }
            coordinates.append(short255: instructionLength)
            instructions += code

            // The box is left out where it is simply the extent of the points.
            if boundingBox(dx: outline.dx, dy: outline.dy) != Array(box) {
                hasBox[glyph >> 3] |= bit
                boxes += box
            }
            // Points that repeat take next to no room in a font, but at least two bytes
            // each here. Half a megabyte can hold sixty million of them.
            guard flags.count + coordinates.count <= maxSize else { throw TypefaceFailure.tooLarge }
        }

        let streams = [contours, points, flags, coordinates, parts, hasBox + boxes, instructions]
        var out: [UInt8] = []
        out.append(u16: 0)
        out.append(u16: anyOverlap ? 1 : 0)
        out.append(u16: UInt16(glyphCount))
        out.append(u16: declaringLongOffsets ? 1 : 0)
        for stream in streams { out.append(u32: UInt32(stream.count)) }
        for stream in streams { out += stream }
        if anyOverlap { out += overlaps }
        return out
    }

    /// Copies the pieces of a composite glyph. Returns whether instructions follow.
    private static func copyParts(from reader: inout ByteReader, to parts: inout [UInt8]) throws -> Bool {
        var hasInstructions = false
        while true {
            let flags = try reader.u16()
            var size = 2 + (flags & PartFlag.words != 0 ? 4 : 2)
            if flags & PartFlag.scale != 0 { size += 2 }
            else if flags & PartFlag.scaleXY != 0 { size += 4 }
            else if flags & PartFlag.matrix != 0 { size += 8 }
            parts.append(u16: flags)
            parts += try reader.take(size)
            if flags & PartFlag.instructions != 0 { hasInstructions = true }
            if flags & PartFlag.more == 0 { return hasInstructions }
        }
    }

    private static func readOutline(
        _ reader: inout ByteReader, pointCount: Int
    ) throws -> (flags: [UInt8], dx: [Int], dy: [Int]) {
        var flags: [UInt8] = []
        flags.reserveCapacity(pointCount)
        while flags.count < pointCount {
            let flag = try reader.u8()
            flags.append(flag)
            if flag & PointFlag.repeats != 0 {
                let count = Int(try reader.u8())
                guard flags.count + count <= pointCount else { throw TypefaceFailure.damaged }
                for _ in 0..<count { flags.append(flag) }
            }
        }
        func steps(short: UInt8, same: UInt8) throws -> [Int] {
            var steps: [Int] = []
            steps.reserveCapacity(pointCount)
            for flag in flags {
                if flag & short != 0 {
                    let size = Int(try reader.u8())
                    steps.append(flag & same != 0 ? size : -size)
                } else {
                    steps.append(flag & same != 0 ? 0 : Int(try reader.i16()))
                }
            }
            return steps
        }
        let dx = try steps(short: PointFlag.shortX, same: PointFlag.sameX)
        let dy = try steps(short: PointFlag.shortY, same: PointFlag.sameY)
        return (flags, dx, dy)
    }

    /// `nil` where there are no points, or where they lie outside what a box can hold.
    private static func boundingBox(dx: [Int], dy: [Int]) -> [UInt8]? {
        guard !dx.isEmpty else { return nil }
        var x = 0, y = 0
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for index in dx.indices {
            x += dx[index]
            y += dy[index]
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
        var box: [UInt8] = []
        for value in [minX, minY, maxX, maxY] {
            guard let value = Int16(exactly: value) else { return nil }
            box.append(i16: value)
        }
        return box
    }

    // MARK: Points as triplets

    /// One step from point to point: a flag that says how large the step is and
    /// which way it goes, and one to four bytes for the rest.
    private static func appendStep(
        dx: Int, dy: Int, onCurve: Bool, flags: inout [UInt8], coordinates: inout [UInt8]
    ) {
        let x = abs(dx), y = abs(dy)
        let signX = dx < 0 ? 0 : 1, signY = dy < 0 ? 0 : 1
        let signs = signX + 2 * signY
        let flag: Int
        if dx == 0, y < 1280 {
            flag = (y & 0xF00) >> 7 + signY
            coordinates.append(UInt8(y & 0xFF))
        } else if dy == 0, x < 1280 {
            flag = 10 + (x & 0xF00) >> 7 + signX
            coordinates.append(UInt8(x & 0xFF))
        } else if x < 65, y < 65 {
            flag = 20 + ((x - 1) & 0x30) + ((y - 1) & 0x30) >> 2 + signs
            coordinates.append(UInt8(((x - 1) & 0xF) << 4 | (y - 1) & 0xF))
        } else if x < 769, y < 769 {
            flag = 84 + 12 * (((x - 1) & 0x300) >> 8) + ((y - 1) & 0x300) >> 6 + signs
            coordinates.append(UInt8((x - 1) & 0xFF))
            coordinates.append(UInt8((y - 1) & 0xFF))
        } else if x < 4096, y < 4096 {
            flag = 120 + signs
            coordinates.append(UInt8(x >> 4))
            coordinates.append(UInt8((x & 0xF) << 4 | y >> 8))
            coordinates.append(UInt8(y & 0xFF))
        } else {
            flag = 124 + signs
            coordinates.append(u16: UInt16(x))
            coordinates.append(u16: UInt16(y))
        }
        flags.append(UInt8(flag) | (onCurve ? 0 : 0x80))
    }

    private static func readStep(flag: UInt8, from coordinates: inout ByteReader) throws -> (dx: Int, dy: Int) {
        let flag = Int(flag & 0x7F)
        func signed(_ value: Int, _ bit: Int) -> Int { bit & 1 != 0 ? value : -value }
        switch flag {
        case ..<10:
            return (0, signed((flag & 14) << 7 + Int(try coordinates.u8()), flag))
        case ..<20:
            return (signed(((flag - 10) & 14) << 7 + Int(try coordinates.u8()), flag), 0)
        case ..<84:
            let base = flag - 20, byte = Int(try coordinates.u8())
            return (signed(1 + (base & 0x30) + byte >> 4, flag), signed(1 + (base & 0x0C) << 2 + byte & 0xF, flag >> 1))
        case ..<120:
            let base = flag - 84
            let x = Int(try coordinates.u8()), y = Int(try coordinates.u8())
            return (signed(1 + (base / 12) << 8 + x, flag), signed(1 + ((base % 12) >> 2) << 8 + y, flag >> 1))
        case ..<124:
            let a = Int(try coordinates.u8()), b = Int(try coordinates.u8()), c = Int(try coordinates.u8())
            return (signed(a << 4 + b >> 4, flag), signed((b & 0xF) << 8 + c, flag >> 1))
        default:
            let x = Int(try coordinates.u16()), y = Int(try coordinates.u16())
            return (signed(x, flag), signed(y, flag >> 1))
        }
    }

    // MARK: - Putting together

    struct Outlines {
        var glyf: [UInt8]
        var loca: [UInt8]
        var longOffsets: Bool
        /// The left edge of every glyph, which `hmtx` may have been stored without.
        var leftEdges: [Int16]
    }

    static func reverse(_ data: [UInt8], glyphCount: Int) throws -> Outlines {
        var header = ByteReader(data)
        _ = try header.u16()
        let options = try header.u16()
        guard Int(try header.u16()) == glyphCount else { throw TypefaceFailure.damaged }
        let wantsLongOffsets = try header.u16() != 0

        var sizes: [Int] = []
        for _ in 0..<7 { sizes.append(Int(try header.u32())) }
        var position = header.offset
        func stream(_ size: Int) throws -> ByteReader {
            defer { position += size }
            return try ByteReader(data, position..<(position + size))
        }
        var contours = try stream(sizes[0]), points = try stream(sizes[1]), flags = try stream(sizes[2])
        var coordinates = try stream(sizes[3]), parts = try stream(sizes[4])
        var boxes = try stream(sizes[5]), instructions = try stream(sizes[6])
        let hasBox = Array(try boxes.take(bitmapSize(glyphCount)))
        var overlaps: [UInt8]?
        if options & 1 != 0 {
            var bitmap = try stream((glyphCount + 7) / 8)
            overlaps = Array(try bitmap.take(bitmap.remaining))
        }

        var glyf: [UInt8] = []
        var starts: [Int] = [0]
        var leftEdges: [Int16] = []
        starts.reserveCapacity(glyphCount + 1)
        leftEdges.reserveCapacity(glyphCount)

        for glyph in 0..<glyphCount {
            let bit = UInt8(0x80) >> UInt8(glyph & 7)
            let boxIsStored = hasBox[glyph >> 3] & bit != 0
            let contourCount = Int(try contours.i16())
            let start = glyf.count

            if contourCount == 0 {
                guard !boxIsStored else { throw TypefaceFailure.damaged }
            } else if contourCount < 0 {
                guard contourCount == -1, boxIsStored else { throw TypefaceFailure.damaged }
                glyf.append(i16: -1)
                glyf += try boxes.take(8)
                if try copyParts(from: &parts, to: &glyf) {
                    let length = try coordinates.short255()
                    glyf.append(u16: UInt16(length))
                    glyf += try instructions.take(length)
                }
            } else {
                var ends: [UInt8] = []
                var pointCount = 0
                for _ in 0..<contourCount {
                    pointCount += try points.short255()
                    guard pointCount > 0, pointCount <= 0x10000 else { throw TypefaceFailure.damaged }
                    ends.append(u16: UInt16(pointCount - 1))
                }
                var onCurve: [Bool] = [], dx: [Int] = [], dy: [Int] = []
                onCurve.reserveCapacity(pointCount); dx.reserveCapacity(pointCount); dy.reserveCapacity(pointCount)
                for _ in 0..<pointCount {
                    let flag = try flags.u8()
                    let step = try readStep(flag: flag, from: &coordinates)
                    // Steps beyond this cannot be written in a TTF.
                    guard Int16(exactly: step.dx) != nil, Int16(exactly: step.dy) != nil else {
                        throw TypefaceFailure.damaged
                    }
                    onCurve.append(flag & 0x80 == 0)
                    dx.append(step.dx)
                    dy.append(step.dy)
                }
                let length = try coordinates.short255()
                let code = try instructions.take(length)

                glyf.append(i16: Int16(contourCount))
                if boxIsStored {
                    glyf += try boxes.take(8)
                } else {
                    guard let box = boundingBox(dx: dx, dy: dy) else { throw TypefaceFailure.damaged }
                    glyf += box
                }
                glyf += ends
                glyf.append(u16: UInt16(length))
                glyf += code
                writeOutline(
                    onCurve: onCurve, dx: dx, dy: dy,
                    overlaps: overlaps.map { $0[glyph >> 3] & bit != 0 } ?? false, to: &glyf
                )
            }

            leftEdges.append(
                glyf.count > start ? Int16(bitPattern: UInt16(glyf[start + 2]) << 8 | UInt16(glyf[start + 3])) : 0
            )
            glyf.padToFour()
            guard glyf.count <= FontTables.maxSize else { throw TypefaceFailure.tooLarge }
            starts.append(glyf.count)
        }

        // Short offsets are stored halved in 16 bits. Written a little differently
        // than before, the outlines may no longer fit that.
        let longOffsets = wantsLongOffsets || glyf.count > 0x1FFFE
        var loca: [UInt8] = []
        loca.reserveCapacity(starts.count * 4)
        for start in starts {
            if longOffsets { loca.append(u32: UInt32(start)) } else { loca.append(u16: UInt16(start / 2)) }
        }
        return Outlines(glyf: glyf, loca: loca, longOffsets: longOffsets, leftEdges: leftEdges)
    }

    private static func writeOutline(onCurve: [Bool], dx: [Int], dy: [Int], overlaps: Bool, to glyf: inout [UInt8]) {
        var packedX: [UInt8] = [], packedY: [UInt8] = []

        func pack(_ step: Int, short: UInt8, same: UInt8, into packed: inout [UInt8]) -> UInt8 {
            if step == 0 { return same }
            if abs(step) < 256 {
                packed.append(UInt8(abs(step)))
                return short | (step > 0 ? same : 0)
            }
            packed.append(i16: Int16(step))
            return 0
        }

        var previous: UInt8?
        var repeatCount: UInt8 = 0
        for index in onCurve.indices {
            var flag = onCurve[index] ? PointFlag.onCurve : 0
            if index == 0, overlaps { flag |= PointFlag.overlaps }
            flag |= pack(dx[index], short: PointFlag.shortX, same: PointFlag.sameX, into: &packedX)
            flag |= pack(dy[index], short: PointFlag.shortY, same: PointFlag.sameY, into: &packedY)

            if flag == previous, repeatCount < 255 {
                if repeatCount == 0 {
                    glyf[glyf.count - 1] |= PointFlag.repeats
                    glyf.append(1)
                } else {
                    glyf[glyf.count - 1] += 1
                }
                repeatCount += 1
            } else {
                glyf.append(flag)
                previous = flag
                repeatCount = 0
            }
        }
        glyf += packedX
        glyf += packedY
    }
}
