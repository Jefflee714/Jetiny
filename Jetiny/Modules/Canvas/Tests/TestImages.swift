import CoreGraphics

/// Synthetic images for this module's tests, plus a way to read pixels back.
///
/// Both helpers address the image in **top-left origin** coordinates, matching
/// the rest of the module, so a test that says "y = 4" means four rows down from
/// the top and a vertical flip anywhere in the pipeline shows up as a failure
/// rather than as a plausible number.
enum TestImages {

    typealias Pixel = (r: UInt8, g: UInt8, b: UInt8, a: UInt8)

    static let clear: Pixel = (0, 0, 0, 0)
    static let white: Pixel = (255, 255, 255, 255)
    static let black: Pixel = (0, 0, 0, 255)
    static let red: Pixel = (255, 0, 0, 255)

    /// Build an image pixel by pixel.
    /// - Parameter alpha: `false` produces a file with no alpha channel, the way
    ///   a lossily encoded photo arrives.
    static func make(
        width: Int,
        height: Int,
        alpha: Bool = true,
        pixel: (Int, Int) -> Pixel
    ) -> CGImage? {
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let p = pixel(x, y)
                let i = (y * width + x) * 4
                buffer[i] = p.r
                buffer[i + 1] = p.g
                buffer[i + 2] = p.b
                buffer[i + 3] = p.a
            }
        }

        let info = alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast

        return buffer.withUnsafeMutableBytes { raw -> CGImage? in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: info.rawValue
            ) else { return nil }
            return context.makeImage()
        }
    }

    /// The whole image as RGBA bytes, row 0 being the top row.
    static func pixels(of image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)

        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? buffer : nil
    }

    /// Read one pixel, addressed from the top-left.
    static func pixel(in image: CGImage, x: Int, y: Int) -> Pixel? {
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let buffer = pixels(of: image) else { return nil }
        let i = (y * image.width + x) * 4
        return (buffer[i], buffer[i + 1], buffer[i + 2], buffer[i + 3])
    }

    /// Whether every pixel is fully opaque — used to confirm a crop landed on
    /// the artwork rather than on the transparent area beside it.
    static func isFullyOpaque(_ image: CGImage) -> Bool {
        guard let buffer = pixels(of: image) else { return false }
        return stride(from: 3, to: buffer.count, by: 4).allSatisfy { buffer[$0] == 255 }
    }
}
