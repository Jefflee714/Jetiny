import CoreText
import Foundation
import Testing
@testable import Jetiny

/// Fonts to test with. The real ones come with macOS; what they do not contain is
/// built by hand.
enum FontSamples {
    private static let folder = "/System/Library/Fonts/Supplemental/"

    /// TrueType outlines, with composite glyphs and instructions.
    static let trueType = URL(fileURLWithPath: folder + "Andale Mono.ttf")
    /// Cubic outlines.
    static let cubic = URL(fileURLWithPath: folder + "NotoSansTifinagh-Regular.otf")

    static func bytes(_ url: URL) throws -> [UInt8] {
        try [UInt8](Data(contentsOf: url))
    }

    // MARK: Read by the system, not by the code under test

    static func open(_ bytes: [UInt8]) throws -> CTFont {
        let descriptor = try #require(CTFontManagerCreateFontDescriptorFromData(Data(bytes) as CFData))
        return CTFontCreateWithFontDescriptor(descriptor, 1000, nil)
    }

    /// How many glyphs differ in shape or width.
    static func differences(_ a: CTFont, _ b: CTFont) -> Int {
        let count = CTFontGetGlyphCount(a)
        guard count == CTFontGetGlyphCount(b) else { return .max }
        return (0..<count).filter { index in
            var glyph = CGGlyph(index), widthA = CGSize.zero, widthB = CGSize.zero
            CTFontGetAdvancesForGlyphs(a, .horizontal, &glyph, &widthA, 1)
            CTFontGetAdvancesForGlyphs(b, .horizontal, &glyph, &widthB, 1)
            return widthA != widthB || outline(a, glyph) != outline(b, glyph)
        }.count
    }

    private static func outline(_ font: CTFont, _ glyph: CGGlyph) -> CGPath? {
        let path = CTFontCreatePathForGlyph(font, glyph, nil)
        return path?.isEmpty == true ? nil : path
    }

    // MARK: Built by hand

    struct Point: Equatable {
        var x: Int, y: Int, onCurve = true
    }

    /// A glyph with one contour, coordinates always written the long way.
    static func glyph(_ points: [Point], instructions: [UInt8] = [], overlaps: Bool = false) -> [UInt8] {
        var data: [UInt8] = []
        data.append(i16: 1)
        for value in [points.map(\.x).min()!, points.map(\.y).min()!, points.map(\.x).max()!, points.map(\.y).max()!] {
            data.append(i16: Int16(value))
        }
        data.append(u16: UInt16(points.count - 1))
        data.append(u16: UInt16(instructions.count))
        data += instructions
        for (index, point) in points.enumerated() {
            data.append((point.onCurve ? 1 : 0) | (index == 0 && overlaps ? 0x40 : 0))
        }
        for axis in [\Point.x, \Point.y] {
            var last = 0
            for point in points {
                data.append(i16: Int16(point[keyPath: axis] - last))
                last = point[keyPath: axis]
            }
        }
        return data
    }

    /// The points of such a glyph, whichever way they are written.
    static func points(_ glyph: ArraySlice<UInt8>) -> (points: [Point], overlaps: Bool) {
        let data = Array(glyph)
        func u16(_ at: Int) -> Int { Int(data[at]) << 8 | Int(data[at + 1]) }
        let count = u16(10) + 1
        var at = 14 + u16(12)
        var flags: [UInt8] = []
        while flags.count < count {
            let flag = data[at]; at += 1
            var times = 1
            if flag & 8 != 0 { times += Int(data[at]); at += 1 }
            flags += Array(repeating: flag, count: times)
        }
        func axis(_ short: UInt8, _ same: UInt8) -> [Int] {
            var value = 0
            return flags.map { flag in
                if flag & short != 0 {
                    value += flag & same != 0 ? Int(data[at]) : -Int(data[at]); at += 1
                } else if flag & same == 0 {
                    value += Int(Int16(bitPattern: UInt16(u16(at)))); at += 2
                }
                return value
            }
        }
        let xs = axis(2, 16), ys = axis(4, 32)
        let points = zip(zip(xs, ys), flags).map { Point(x: $0.0, y: $0.1, onCurve: $1 & 1 != 0) }
        return (points, flags[0] & 0x40 != 0)
    }

    /// The least that counts as a font, with short offsets.
    static func font(_ glyphs: [[UInt8]]) -> FontTables {
        var glyf: [UInt8] = [], loca: [UInt8] = []
        for glyph in glyphs {
            loca.append(u16: UInt16(glyf.count / 2))
            glyf += glyph
            if glyf.count % 2 != 0 { glyf.append(0) }
        }
        loca.append(u16: UInt16(glyf.count / 2))
        var maxp: [UInt8] = []
        maxp.append(u32: 0x0001_0000)
        maxp.append(u16: UInt16(glyphs.count))
        return FontTables(flavor: FontTag(value: 0x0001_0000), tables: [
            .init(tag: "head", data: [UInt8](repeating: 0, count: 54)),
            .init(tag: "maxp", data: maxp),
            .init(tag: "cmap", data: [0, 0, 0, 0]),
            .init(tag: "glyf", data: glyf),
            .init(tag: "loca", data: loca),
        ])
    }

    static func offsets(_ font: FontTables) throws -> [Int] {
        let long = try #require(font["head"])[51] != 0
        var reader = ByteReader(try #require(font["loca"]))
        var offsets: [Int] = []
        while reader.remaining > 0 { offsets.append(long ? Int(try reader.u32()) : 2 * Int(try reader.u16())) }
        return offsets
    }
}
