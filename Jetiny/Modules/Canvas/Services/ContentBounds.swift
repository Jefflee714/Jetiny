import CoreGraphics

/// Finds where the actual artwork is inside an image file.
///
/// This is the difference between a brand wall that looks even and one that does
/// not. Vendor logo files are wildly inconsistent about their own margins: one
/// arrives cropped tight to the mark, the next has 15% transparent padding baked
/// in, a third is a JPEG on white. Scaling the *files* to a uniform size makes
/// the padded ones look smaller than everything else — which is the exact
/// problem the tool exists to solve.
///
/// So: find the real edges of the artwork first, then apply the user's padding
/// to that.
///
/// **Call this on a working-size image, not a full-resolution original.** It
/// materialises an RGBA buffer of the image's own dimensions, so a 5000×5000
/// source would cost about 100 MB for no benefit — the output is a few hundred
/// pixels across and the bounds scale proportionally.
enum ContentBounds {

    enum TrimMode: String, Sendable, CaseIterable {
        /// Transparent edges are background. For proper cut-out logos.
        case alpha
        /// Near-white edges are background. For logos supplied as JPEG.
        case nearWhite
        /// Use `alpha` when something in the image is transparent, `nearWhite` otherwise.
        case auto
    }

    /// The artwork's bounding box in image pixels, top-left origin.
    ///
    /// Returns `nil` when every pixel reads as background — an empty file, or a
    /// white-on-white image. The caller must treat that as a failure to process
    /// rather than silently emitting a blank canvas.
    ///
    /// - Parameter tolerance: 0…1. How far from fully transparent (or fully
    ///   white) still counts as background. A lossily encoded file has ringing
    ///   artefacts around its edges, so an exact match finds almost nothing;
    ///   0.02 is a reasonable default.
    static func detect(in image: CGImage, mode: TrimMode, tolerance: Double) -> CGRect? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        guard let pixels = rgbaPixels(of: image) else { return nil }

        let cutoff = UInt8(clamping: Int((max(0, min(1, tolerance)) * 255).rounded()))
        let effectiveMode = resolve(mode, pixels: pixels, cutoff: cutoff)

        var minX = width, minY = height, maxX = -1, maxY = -1

        for y in 0..<height {
            let row = y * width * 4
            for x in 0..<width {
                let i = row + x * 4
                let isContent: Bool
                switch effectiveMode {
                case .alpha, .auto:
                    isContent = pixels[i + 3] > cutoff
                case .nearWhite:
                    // A transparent pixel is background too, whatever its colour.
                    isContent = pixels[i + 3] > cutoff
                        && (pixels[i] < 255 - cutoff
                            || pixels[i + 1] < 255 - cutoff
                            || pixels[i + 2] < 255 - cutoff)
                }
                guard isContent else { continue }
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }

        guard maxX >= minX, maxY >= minY else { return nil }

        return CGRect(
            x: minX, y: minY,
            width: maxX - minX + 1,
            height: maxY - minY + 1
        )
    }

    /// Goes by the pixels, not by whether the image has an alpha channel: the system
    /// gives every HEIC and AVIF one, and many a white-background PNG has one with
    /// nothing transparent in it. Looking for transparent edges finds none there.
    private static func resolve(_ mode: TrimMode, pixels: [UInt8], cutoff: UInt8) -> TrimMode {
        guard mode == .auto else { return mode }
        let hasTransparency = stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] <= cutoff }
        return hasTransparency ? .alpha : .nearWhite
    }

    /// Redraw into a known layout so the scan does not have to cope with every
    /// colour space, bit depth and channel order a source file might use.
    /// Row 0 of the returned buffer is the **top** row of the image.
    private static func rgbaPixels(of image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)

        let success = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }

            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        return success ? buffer : nil
    }
}
