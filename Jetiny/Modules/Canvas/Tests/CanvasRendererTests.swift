import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Jetiny

/// Tests for cropping and drawing.
///
/// These exist for one reason above all others: Core Graphics contexts have a
/// bottom-left origin, this module works top-left, and `CGImage.cropping(to:)`
/// uses a third convention of its own. A mistake in any of them produces a file
/// that opens fine, looks like a logo, and has its padding on the wrong side —
/// the sort of thing nobody catches until thirty of them are on a wall.
struct CanvasRendererTests {

    private func settings(
        canvas: Int = 100,
        padding: Int = 0,
        alignment: CanvasAlignment = .topLeft,
        upscale: Bool = false,
        trim: Bool = true,
        background: CanvasBackground = .transparent
    ) -> CanvasSettings {
        var s = CanvasSettings()
        s.canvasWidth = canvas
        s.canvasHeight = canvas
        s.padding = EdgeInsetsPx(uniform: padding)
        s.alignment = alignment
        s.allowUpscale = upscale
        s.trimWhitespace = trim
        s.background = background
        return s
    }

    private func placement(_ rect: CGRect, scale: Double = 1) -> CanvasLayout.Placement {
        CanvasLayout.Placement(
            rect: rect,
            scale: scale,
            margins: EdgeMargins(top: 0, left: 0, bottom: 0, right: 0)
        )
    }

    // MARK: - Drawing position

    @Test("Artwork lands where the placement says, measured from the top")
    func drawsAtTopLeftOrigin() throws {
        let artwork = try #require(TestImages.make(width: 10, height: 10) { _, _ in TestImages.red })

        let composed = try #require(CanvasRenderer.compose(
            artwork: artwork,
            placement: placement(CGRect(x: 20, y: 5, width: 10, height: 10)),
            canvas: CGSize(width: 100, height: 100),
            background: .transparent
        ))

        // Inside the placed rectangle.
        let inside = try #require(TestImages.pixel(in: composed, x: 25, y: 10))
        #expect(inside.a == 255)
        #expect(inside.r > 200 && inside.g < 60)

        // The mirror position, where a vertical flip would have put it.
        let mirrored = try #require(TestImages.pixel(in: composed, x: 25, y: 90))
        #expect(mirrored.a == 0, "artwork was drawn upside down")
    }

    @Test("Top-left alignment puts artwork in the top-left of the output")
    func topLeftAlignmentEndToEnd() throws {
        let artwork = try #require(TestImages.make(width: 10, height: 10) { _, _ in TestImages.red })

        let place = CanvasLayout.place(
            content: CGSize(width: 10, height: 10),
            in: CGSize(width: 100, height: 100),
            padding: .zero,
            alignment: .topLeft,
            allowUpscale: false
        )
        let composed = try #require(CanvasRenderer.compose(
            artwork: artwork, placement: place,
            canvas: CGSize(width: 100, height: 100), background: .transparent
        ))

        #expect(try #require(TestImages.pixel(in: composed, x: 5, y: 5)).a == 255)
        #expect(try #require(TestImages.pixel(in: composed, x: 5, y: 95)).a == 0)
    }

    @Test("Centred artwork leaves the canvas edges empty")
    func centredLeavesEdgesEmpty() throws {
        let artwork = try #require(TestImages.make(width: 20, height: 20) { _, _ in TestImages.red })

        let place = CanvasLayout.place(
            content: CGSize(width: 20, height: 20),
            in: CGSize(width: 100, height: 100),
            padding: EdgeInsetsPx(uniform: 10),
            alignment: .center,
            allowUpscale: false
        )
        let composed = try #require(CanvasRenderer.compose(
            artwork: artwork, placement: place,
            canvas: CGSize(width: 100, height: 100), background: .transparent
        ))

        #expect(try #require(TestImages.pixel(in: composed, x: 50, y: 50)).a == 255)
        for corner in [(1, 1), (98, 1), (1, 98), (98, 98)] {
            #expect(try #require(TestImages.pixel(in: composed, x: corner.0, y: corner.1)).a == 0)
        }
    }

    // MARK: - Background

    @Test("A transparent background leaves the canvas clear")
    func transparentBackground() throws {
        let artwork = try #require(TestImages.make(width: 4, height: 4) { _, _ in TestImages.red })

        let composed = try #require(CanvasRenderer.compose(
            artwork: artwork,
            placement: placement(CGRect(x: 40, y: 40, width: 4, height: 4)),
            canvas: CGSize(width: 100, height: 100),
            background: .transparent
        ))

        #expect(try #require(TestImages.pixel(in: composed, x: 2, y: 2)).a == 0)
    }

    @Test("A solid background fills the whole canvas")
    func solidBackground() throws {
        let artwork = try #require(TestImages.make(width: 4, height: 4) { _, _ in TestImages.red })

        let composed = try #require(CanvasRenderer.compose(
            artwork: artwork,
            placement: placement(CGRect(x: 40, y: 40, width: 4, height: 4)),
            canvas: CGSize(width: 100, height: 100),
            background: .white
        ))

        let corner = try #require(TestImages.pixel(in: composed, x: 2, y: 2))
        #expect(corner.a == 255)
        #expect(corner.r > 250 && corner.g > 250 && corner.b > 250)
    }

    @Test("The composed image is exactly the canvas size")
    func outputMatchesCanvasSize() throws {
        let artwork = try #require(TestImages.make(width: 7, height: 3) { _, _ in TestImages.red })

        let composed = try #require(CanvasRenderer.compose(
            artwork: artwork,
            placement: placement(CGRect(x: 0, y: 0, width: 7, height: 3)),
            canvas: CGSize(width: 640, height: 480),
            background: .transparent
        ))

        #expect(composed.width == 640)
        #expect(composed.height == 480)
    }

    // MARK: - Cropping

    @Test("Cropping keeps the artwork, not the transparent area beside it")
    func cropLandsOnTheArtwork() throws {
        // Opaque block at x 30…49, y 10…19 — off-centre in both directions, so a
        // flip or a swap of axes lands on transparent pixels.
        let image = try #require(TestImages.make(width: 100, height: 100) { x, y in
            (30...49).contains(x) && (10...19).contains(y) ? TestImages.white : TestImages.clear
        })

        let cropped = try CanvasRenderer.crop(image, settings: settings(), override: .none)

        #expect(cropped.width == 20)
        #expect(cropped.height == 10)
        #expect(TestImages.isFullyOpaque(cropped), "crop landed off the artwork")
    }

    @Test("Trimming off leaves the image untouched")
    func cropDisabledKeepsFullFrame() throws {
        let image = try #require(TestImages.make(width: 100, height: 100) { x, y in
            (30...49).contains(x) && (10...19).contains(y) ? TestImages.white : TestImages.clear
        })

        let cropped = try CanvasRenderer.crop(image, settings: settings(trim: false), override: .none)

        #expect(cropped.width == 100)
        #expect(cropped.height == 100)
    }

    @Test("A per-item override can turn trimming off for one image")
    func overrideDisablesTrimming() throws {
        let image = try #require(TestImages.make(width: 100, height: 100) { x, y in
            (30...49).contains(x) && (10...19).contains(y) ? TestImages.white : TestImages.clear
        })

        let cropped = try CanvasRenderer.crop(
            image, settings: settings(trim: true),
            override: ItemOverride(trimWhitespace: false)
        )

        #expect(cropped.width == 100)
    }

    @Test("An image with nothing in it fails rather than producing a blank canvas")
    func emptyImageFails() throws {
        let image = try #require(TestImages.make(width: 30, height: 30) { _, _ in TestImages.clear })

        #expect(throws: CanvasFailure.noArtworkFound) {
            _ = try CanvasRenderer.crop(image, settings: settings(), override: .none)
        }
    }

    // MARK: - End to end, against a real file

    private func withTempDir(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JetinyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    /// Write a logo-shaped PNG: an opaque block surrounded by transparent padding,
    /// the way a vendor's file usually arrives.
    private func writeLogo(to url: URL, size: Int = 200, block: ClosedRange<Int> = 60...139) throws {
        let image = try #require(TestImages.make(width: size, height: size) { x, y in
            block.contains(x) && block.contains(y) ? TestImages.red : TestImages.clear
        })
        let sink = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(sink, image, nil)
        #expect(CGImageDestinationFinalize(sink))
    }

    @Test("A full render writes a canvas-sized PNG beside the source")
    func rendersToDisk() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("acme-logo.png")
            try writeLogo(to: source)

            var s = settings(canvas: 500, padding: 40, alignment: .center, upscale: true)
            s.outputDirectoryURL = dir

            let output = try CanvasRenderer().render(source: source, settings: s)

            #expect(FileManager.default.fileExists(atPath: output.url.path))
            #expect(output.url.lastPathComponent == "acme-logo_jetiny.png")
            #expect(output.byteSize > 0)

            let written = try #require(CGImage.thumbnail(from: output.url, maxPixelSize: 4096))
            #expect(written.width == 500)
            #expect(written.height == 500)
        }
    }

    @Test("Rendering never touches the source file")
    func sourceIsUntouched() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try writeLogo(to: source)
            let before = try Data(contentsOf: source)

            var s = settings(canvas: 300, padding: 20, alignment: .center, upscale: true)
            s.outputDirectoryURL = dir
            _ = try CanvasRenderer().render(source: source, settings: s)

            let after = try Data(contentsOf: source)
            #expect(before == after, "the source file was modified")
        }
    }

    @Test("A second render of the same source does not overwrite the first")
    func repeatedRendersDoNotOverwrite() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try writeLogo(to: source)

            var s = settings(canvas: 200, padding: 10, alignment: .center, upscale: true)
            s.outputDirectoryURL = dir

            let first = try CanvasRenderer().render(source: source, settings: s)
            let second = try CanvasRenderer().render(source: source, settings: s)

            #expect(first.url != second.url)
            #expect(FileManager.default.fileExists(atPath: first.url.path))
            #expect(FileManager.default.fileExists(atPath: second.url.path))
        }
    }

    @Test("Built-in padding is removed, so the artwork fills the safe box")
    func builtInPaddingIsIgnored() throws {
        try withTempDir { dir in
            // 200×200 file whose artwork is only the middle 80×80.
            let source = dir.appendingPathComponent("padded.png")
            try writeLogo(to: source, size: 200, block: 60...139)

            var s = settings(canvas: 200, padding: 20, alignment: .center, upscale: true)
            s.outputDirectoryURL = dir

            let output = try CanvasRenderer().render(source: source, settings: s)

            // Safe box is 160×160; the artwork should have been scaled up to it
            // rather than staying at its original 80×80.
            #expect(abs(output.placement.rect.width - 160) < 1.5)
            #expect(output.placement.scale > 1.5)
        }
    }

    // MARK: - Working resolution

    @Test("Working resolution has headroom over the output but stays bounded")
    func workingResolutionIsBounded() {
        var small = CanvasSettings()
        small.canvasWidth = 500
        small.canvasHeight = 500
        #expect(CanvasRenderer.workingPixelSize(for: small) == 1500)

        var large = CanvasSettings()
        large.canvasWidth = 4000
        large.canvasHeight = 4000
        large.scaleMultiplier = 2
        #expect(CanvasRenderer.workingPixelSize(for: large) == 4096)
    }

    @Test("A 2× multiplier scales the canvas and the padding together")
    func retinaKeepsTheSameComposition() {
        var oneX = CanvasSettings()
        oneX.padding = EdgeInsetsPx(uniform: 40)
        var twoX = oneX
        twoX.scaleMultiplier = 2

        #expect(twoX.outputSize.width == oneX.outputSize.width * 2)
        #expect(twoX.outputPadding.left == oneX.outputPadding.left * 2)

        // Same picture at both sizes: the artwork occupies the same fraction.
        let a = CanvasLayout.place(content: CGSize(width: 200, height: 100),
                                   in: oneX.outputSize, padding: oneX.outputPadding,
                                   alignment: .center, allowUpscale: true)
        let b = CanvasLayout.place(content: CGSize(width: 200, height: 100),
                                   in: twoX.outputSize, padding: twoX.outputPadding,
                                   alignment: .center, allowUpscale: true)

        #expect(abs(a.rect.width / oneX.outputSize.width
                    - b.rect.width / twoX.outputSize.width) < 0.0001)
    }
}
