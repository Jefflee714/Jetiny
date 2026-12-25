import Testing
import CoreGraphics
@testable import Jetiny

/// Tests for artwork-edge detection.
///
/// Built on synthetic images so the expected answer is known exactly. The
/// vertical-orientation test earns its place: Core Graphics contexts use a
/// bottom-left origin while this module works top-left, and a flip there would
/// place every logo's padding on the wrong side — visible only once a client's
/// wall is already built.
struct ContentBoundsTests {

    /// Build an image pixel by pixel. `alpha: false` produces a file with no
    /// alpha channel, the way a JPEG arrives.
    private func makeImage(
        width: Int,
        height: Int,
        alpha: Bool = true,
        pixel: (Int, Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)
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

    private let clear: (r: UInt8, g: UInt8, b: UInt8, a: UInt8) = (0, 0, 0, 0)
    private let white: (r: UInt8, g: UInt8, b: UInt8, a: UInt8) = (255, 255, 255, 255)
    private let black: (r: UInt8, g: UInt8, b: UInt8, a: UInt8) = (0, 0, 0, 255)

    // MARK: - Transparent padding

    @Test("A shape on a transparent background is located exactly")
    func findsOpaqueRegion() throws {
        // Opaque block at x 30…49, y 10…19 — deliberately not centred vertically.
        let image = try #require(makeImage(width: 100, height: 100) { x, y in
            (30...49).contains(x) && (10...19).contains(y) ? white : clear
        })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .alpha, tolerance: 0.02))

        #expect(bounds == CGRect(x: 30, y: 10, width: 20, height: 10))
    }

    @Test("The vertical origin is the top of the image, not the bottom")
    func verticalOriginIsTopLeft() throws {
        // A single opaque row near the top. If the scan were flipped this would
        // report y = 95 instead of y = 4.
        let image = try #require(makeImage(width: 20, height: 100) { _, y in
            y == 4 ? white : clear
        })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .alpha, tolerance: 0.02))

        #expect(bounds.minY == 4)
        #expect(bounds.height == 1)
    }

    @Test("Artwork already flush to the edges returns the whole image")
    func noPaddingReturnsFullFrame() throws {
        let image = try #require(makeImage(width: 40, height: 25) { _, _ in white })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .alpha, tolerance: 0.02))

        #expect(bounds == CGRect(x: 0, y: 0, width: 40, height: 25))
    }

    @Test("A fully transparent image has no artwork")
    func fullyTransparentIsNil() throws {
        let image = try #require(makeImage(width: 30, height: 30) { _, _ in clear })

        #expect(ContentBounds.detect(in: image, mode: .alpha, tolerance: 0.02) == nil)
    }

    @Test("A single opaque pixel is found")
    func singlePixel() throws {
        let image = try #require(makeImage(width: 50, height: 50) { x, y in
            x == 7 && y == 41 ? white : clear
        })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .alpha, tolerance: 0.02))

        #expect(bounds == CGRect(x: 7, y: 41, width: 1, height: 1))
    }

    // MARK: - White backgrounds

    @Test("A dark shape on white is located when trimming near-white")
    func findsShapeOnWhite() throws {
        let image = try #require(makeImage(width: 80, height: 60, alpha: false) { x, y in
            (20...39).contains(x) && (5...14).contains(y) ? black : white
        })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .nearWhite, tolerance: 0.02))

        #expect(bounds == CGRect(x: 20, y: 5, width: 20, height: 10))
    }

    @Test("An all-white image has no artwork")
    func allWhiteIsNil() throws {
        let image = try #require(makeImage(width: 20, height: 20, alpha: false) { _, _ in white })

        #expect(ContentBounds.detect(in: image, mode: .nearWhite, tolerance: 0.02) == nil)
    }

    @Test("Tolerance decides how close to white still counts as background")
    func toleranceBoundary() throws {
        // tolerance 0.02 → cutoff 5 → anything at or above 250 is background.
        let justBackground = try #require(makeImage(width: 10, height: 10, alpha: false) { x, _ in
            x == 5 ? (250, 250, 250, 255) : white
        })
        let justArtwork = try #require(makeImage(width: 10, height: 10, alpha: false) { x, _ in
            x == 5 ? (249, 249, 249, 255) : white
        })

        #expect(ContentBounds.detect(in: justBackground, mode: .nearWhite, tolerance: 0.02) == nil)
        #expect(ContentBounds.detect(in: justArtwork, mode: .nearWhite, tolerance: 0.02) != nil)
    }

    // MARK: - Automatic mode

    @Test("Auto uses transparency when the image has any")
    func autoPrefersAlpha() throws {
        // White artwork on a transparent background: near-white trimming would
        // find nothing here, alpha finds the block.
        let image = try #require(makeImage(width: 40, height: 40) { x, y in
            (10...19).contains(x) && (10...19).contains(y) ? white : clear
        })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .auto, tolerance: 0.02))
        #expect(bounds == CGRect(x: 10, y: 10, width: 10, height: 10))
    }

    @Test("Auto falls back to near-white for a file with no alpha channel")
    func autoFallsBackToNearWhite() throws {
        let image = try #require(makeImage(width: 40, height: 40, alpha: false) { x, y in
            (10...19).contains(x) && (10...19).contains(y) ? black : white
        })

        let bounds = try #require(ContentBounds.detect(in: image, mode: .auto, tolerance: 0.02))
        #expect(bounds == CGRect(x: 10, y: 10, width: 10, height: 10))
    }

    @Test("Auto trims a white background even when the file claims to have transparency")
    func autoIgnoresAnUnusedAlphaChannel() throws {
        let image = try #require(makeImage(width: 40, height: 40, alpha: true) { x, y in
            (10...19).contains(x) && (10...19).contains(y) ? black : white
        })

        #expect(image.alphaInfo == .premultipliedLast)
        let bounds = try #require(ContentBounds.detect(in: image, mode: .auto, tolerance: 0.02))
        #expect(bounds == CGRect(x: 10, y: 10, width: 10, height: 10))
    }
}
