import CoreGraphics
import Foundation
import ImageIO

/// Writes ICO files: one file holding the same picture at several sizes.
enum IconEncoder {
    /// The sizes macOS can put in an ICO. It refuses any other size, and anything
    /// that is not square.
    static let sizes = [16, 24, 32, 48, 64, 128, 256]

    /// The chosen sizes an image of this size can fill. Larger ones are left out,
    /// because enlarging an image only makes a blurry icon.
    static func usableSizes(_ chosen: Set<Int>, width: Int, height: Int) -> [Int] {
        sizes.filter { chosen.contains($0) && $0 <= max(width, height) }
    }

    /// Scales an image, keeping its proportions, so that its longer side is `side`.
    static func fit(_ image: CGImage, side: Int) -> CGImage? {
        let scale = Double(side) / Double(max(image.width, image.height))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        return draw(image, width: width, height: height, frameWidth: width, frameHeight: height)
    }

    /// Centres an image on a transparent square.
    static func square(_ image: CGImage, side: Int) -> CGImage? {
        draw(image, width: image.width, height: image.height, frameWidth: side, frameHeight: side)
    }

    /// Writes the images into one file, in the order given.
    ///
    /// The system encodes each size, but refuses to put more than six in a file.
    /// So every size is made as an icon of its own, and the parts are joined here.
    static func write(_ frames: [CGImage], typeIdentifier: String, to url: URL) throws {
        let icons = try frames.map { try encode($0, typeIdentifier: typeIdentifier) }

        // The header: two reserved bytes, type 1 (icon), and the number of images.
        var file = Data([0, 0, 1, 0, UInt8(icons.count), 0])
        var offset = headerLength + entryLength * icons.count
        for icon in icons {
            // Everything but the position stays as the system wrote it.
            file += icon.entry.prefix(entryLength - 4)
            withUnsafeBytes(of: UInt32(offset).littleEndian) { file += $0 }
            offset += icon.image.count
        }
        for icon in icons { file += icon.image }

        do { try file.write(to: url) } catch { throw ProcessingFailure.cannotWriteImage }
    }

    private static let headerLength = 6
    /// Per image: its size and colours, then its length and position in the file.
    private static let entryLength = 16

    private static func encode(
        _ frame: CGImage, typeIdentifier: String
    ) throws -> (entry: Data, image: Data) {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, typeIdentifier as CFString, 1, nil
        ) else { throw ProcessingFailure.cannotCreateImageOutput }
        CGImageDestinationAddImage(destination, frame, nil)
        guard CGImageDestinationFinalize(destination) else { throw ProcessingFailure.cannotWriteImage }

        let bytes = [UInt8](output as Data)
        func number(at position: Int) -> Int {
            (0..<4).reduce(0) { $0 | Int(bytes[position + $1]) << (8 * $1) }
        }
        guard bytes.count > headerLength + entryLength, bytes[4] == 1 else {
            throw ProcessingFailure.cannotWriteImage
        }
        let length = number(at: headerLength + 8), start = number(at: headerLength + 12)
        guard length > 0, start >= headerLength + entryLength, start + length <= bytes.count else {
            throw ProcessingFailure.cannotWriteImage
        }
        return (Data(bytes[headerLength..<headerLength + entryLength]), Data(bytes[start..<start + length]))
    }

    /// The images inside an ICO, smallest first.
    static func read(_ url: URL) throws -> [CGImage] {
        // The data is read right away, so the file may be deleted afterwards.
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw ProcessingFailure.cannotReadImage
        }
        return (0..<CGImageSourceGetCount(source))
            .compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
            .sorted { $0.width < $1.width }
    }

    /// Always in sRGB: an ICO has no room for a colour profile, so anything else
    /// would be shown with shifted colours.
    private static func draw(
        _ image: CGImage, width: Int, height: Int, frameWidth: Int, frameHeight: Int
    ) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: frameWidth, height: frameHeight,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: (frameWidth - width) / 2, y: (frameHeight - height) / 2, width: width, height: height
        ))
        return context.makeImage()
    }
}
