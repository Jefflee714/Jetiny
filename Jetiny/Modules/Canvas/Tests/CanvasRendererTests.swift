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

    @Test("A PNG that does not fit on the disk is a failure, however little is missing")
    func fullDisk() throws {
        func hdiutil(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = arguments + ["-quiet"]
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }

        try withTempDir { dir in
            let disk = dir.appendingPathComponent("disk"), dmg = dir.appendingPathComponent("disk.dmg")
            try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
            // HFS+ says how much is free to the byte, and APFS only after a while.
            try hdiutil("create", "-size", "6m", "-fs", "HFS+", "-volname", "JetinyTest", dmg.path)
            try hdiutil("attach", dmg.path, "-nobrowse", "-mountpoint", disk.path)
            defer { try? hdiutil("detach", disk.path, "-force") }

            // Nothing that compresses well, so that the file has some size.
            let picture = try #require(TestImages.make(width: 500, height: 400) { _, _ in
                (.random(in: 0...255), .random(in: 0...255), .random(in: 0...255), 255)
            })
            let whole = dir.appendingPathComponent("whole.png")
            try CanvasRenderer.encode(picture, to: whole)
            let size = try Data(contentsOf: whole).count

            let url = disk.appendingPathComponent("picture.png"), filler = disk.appendingPathComponent("filler")
            func leave(_ bytes: Int) throws {
                try? FileManager.default.removeItem(at: filler)
                var volume = statfs()
                try #require(statfs(disk.path, &volume) == 0)
                try Data(count: Int(volume.f_bavail) * Int(volume.f_bsize) - bytes).write(to: filler)
            }

            // Room for all but the last block, for half, and for hardly anything.
            for room in [(size - 1) / 4096 * 4096, size / 2, 8192] {
                try leave(room)
                #expect(throws: CanvasFailure.cannotEncodeImage, "\(size) bytes with room for \(room)") {
                    try CanvasRenderer.encode(picture, to: url)
                }
                #expect(!FileManager.default.fileExists(atPath: url.path))
            }
            try leave(size * 2)
            try CanvasRenderer.encode(picture, to: url)
            #expect(try Data(contentsOf: url).count == size)
        }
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

    // MARK: - What is accepted

    @Test("Images are accepted, and an SVG is recognised but not taken")
    func svgIsNotAccepted() throws {
        try withTempDir { dir in
            let logo = dir.appendingPathComponent("logo.png")
            try writeLogo(to: logo)
            #expect(CanvasItem(url: logo) != nil)
            #expect(!CanvasItem.isSVG(logo))

            for name in ["logo.svg", "LOGO.SVG"] {
                let svg = dir.appendingPathComponent(name)
                try Data("<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'/>".utf8).write(to: svg)
                #expect(CanvasItem(url: svg) == nil)
                #expect(CanvasItem.isSVG(svg))
            }
        }
    }

    // MARK: - Thumbnails against the file

    /// Judging evenness is what the grid is for, so a logo has to take up the same
    /// part of a tile as of the file, enlarged or not.
    @Test("A grid tile shows the artwork at the size it has in the file", arguments: [
        (canvas: 500, multiplier: 1, source: 200), (500, 3, 200), (1_600, 1, 1_000),
        (1_600, 2, 1_800), (120, 2, 60), (100, 1, 900),
    ], [true, false])
    func gridMatchesTheFile(sizes: (canvas: Int, multiplier: Int, source: Int), upscale: Bool) throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            // The logo itself is the middle two fifths of the picture.
            try writeLogo(to: source, size: sizes.source, block: sizes.source * 3 / 10...sizes.source * 7 / 10 - 1)

            var rules = settings(canvas: sizes.canvas, padding: 10, alignment: .center, upscale: upscale)
            rules.scaleMultiplier = sizes.multiplier
            let file = try CanvasRenderer.makeImage(source: source, settings: rules)
            let tile = try CanvasRenderer.makeImage(source: source, settings: rules.thumbnailRules(maxSide: 200))

            let inFile = file.placement.rect.width / Double(file.image.width)
            let inTile = tile.placement.rect.width / Double(tile.image.width)
            #expect(abs(inFile - inTile) < 0.02, "\(inTile) of the tile, \(inFile) of the file")
        }
    }

    // MARK: - Large sources that are mostly margin

    /// A square of `art` pixels in the middle of a transparent picture of `size`. Drawn
    /// rather than set pixel by pixel, because these are large.
    private func writeWideMargins(to url: URL, size: Int, art: Int) throws {
        let context = try #require(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: (size - art) / 2, y: (size - art) / 2, width: art, height: art))
        let image = try #require(context.makeImage())
        let sink = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(sink, image, nil)
        #expect(CGImageDestinationFinalize(sink))
    }

    @Test("Without enlarging, a logo keeps its own size however large its margins are", arguments: [
        // canvas, multiplier, size of the picture, size of the logo, width expected
        (500, 1, 3_000, 300, 300), (500, 1, 6_000, 300, 300), (150, 2, 2_000, 200, 200),
        (500, 1, 1_501, 300, 300), (100, 1, 1_500, 150, 100), (200, 1, 1_500, 1_000, 200),
    ])
    func keepsItsOwnSize(canvas: Int, multiplier: Int, size: Int, art: Int, expected: Int) throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try writeWideMargins(to: source, size: size, art: art)
            var rules = settings(canvas: canvas, alignment: .center, upscale: false)
            rules.scaleMultiplier = multiplier

            let file = try CanvasRenderer.makeImage(source: source, settings: rules)
            #expect(abs(file.placement.rect.width - Double(expected)) < 2.5, "\(file.placement.rect.width)")

            // Judged in the grid, so it has to have the same size there.
            let tile = try CanvasRenderer.makeImage(source: source, settings: rules.thumbnailRules(maxSide: 200))
            let inFile = file.placement.rect.width / Double(file.image.width)
            let inTile = tile.placement.rect.width / Double(tile.image.width)
            #expect(abs(inFile - inTile) < 0.02, "\(inTile) of the tile, \(inFile) of the file")
        }
    }

    @Test("A logo with large margins is as sharp in the file as in the source")
    func staysSharp() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try writeWideMargins(to: source, size: 3_000, art: 300)
            let file = try CanvasRenderer.makeImage(
                source: source, settings: settings(canvas: 500, alignment: .center, upscale: false)
            )
            // From 100 up to 400, with nothing in between clear and solid.
            #expect(try #require(TestImages.pixel(in: file.image, x: 99, y: 250)).a == 0)
            #expect(try #require(TestImages.pixel(in: file.image, x: 100, y: 250)).a == 255)
            #expect(try #require(TestImages.pixel(in: file.image, x: 399, y: 250)).a == 255)
            #expect(try #require(TestImages.pixel(in: file.image, x: 400, y: 250)).a == 0)
        }
    }

    /// The logo is white with a black line one pixel wide. Decoded at half the size the
    /// line is grey for good, and stretching it back does not bring it back.
    @Test("Enlarging uses the pixels the source has before it stretches any", arguments: [
        // size of the canvas, scale of this one image
        (500, 1.0), (300, 1.5),
    ])
    func enlargingUsesTheSource(canvas: Int, scale: Double) throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            let context = try #require(CGContext(
                data: nil, width: 3_000, height: 3_000, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 1_250, y: 1_250, width: 500, height: 500))
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 1_500, y: 1_250, width: 1, height: 500))
            let sink = try #require(CGImageDestinationCreateWithURL(
                source as CFURL, UTType.png.identifier as CFString, 1, nil
            ))
            CGImageDestinationAddImage(sink, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(sink))

            var rules = settings(canvas: canvas, padding: canvas / 10, alignment: .center, upscale: true)
            rules.trimMode = .alpha
            let file = try CanvasRenderer.makeImage(
                source: source, settings: rules, override: ItemOverride(scale: scale)
            )
            #expect(abs(file.placement.rect.width - Double(canvas) * 0.8 * scale) < 1)
            #expect(file.placement.scale <= 1, "stretched \(file.placement.scale)×")

            let pixels = try #require(TestImages.pixels(of: file.image))
            let row = canvas / 2 * canvas
            let darkest = (canvas / 2 - 5...canvas / 2 + 5).map { pixels[(row + $0) * 4] }.min() ?? 255
            #expect(darkest < 110, "the line is only \(darkest)")
        }
    }

    @Test("The preview is the file, pixel for pixel, also when the source is decoded twice", arguments: [true, false])
    func previewIsTheFile(upscale: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JetinyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("logo.png")
        try writeWideMargins(to: source, size: 3_000, art: 300)

        let rules = settings(canvas: 500, padding: 10, alignment: .bottom, upscale: upscale)
        let file = try CanvasRenderer.makeImage(source: source, settings: rules)
        for _ in 0..<2 {   // decoded, then from the cache
            let preview = try await CanvasRenderer.makeImageUsingCache(source: source, settings: rules)
            #expect(preview.placement == file.placement)
            #expect(TestImages.pixels(of: preview.image) == TestImages.pixels(of: file.image))
        }
    }

    @Test("Artwork cut from a large decode does not keep the whole picture in memory")
    func largeDecodeIsLetGo() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try writeWideMargins(to: source, size: 3_000, art: 300)
            let rules = settings(canvas: 500, upscale: false)

            let first = try CanvasRenderer.artwork(source: source, settings: rules)
            let side = try #require(CanvasRenderer.largerSide(for: first, settings: rules))
            #expect(side == 3_000)
            let artwork = try CanvasRenderer.artwork(source: source, settings: rules, side: side)
            #expect(artwork.image.width == 300)
            // A row of a crop is as long as a row of what it was cut from.
            #expect(artwork.image.bytesPerRow < 3_000)
            #expect(CanvasRenderer.largerSide(for: artwork, settings: rules) == nil)
        }
    }

    @Test("Only a logo that has pixels left in the source is decoded again")
    func decodesAgainOnlyWhenNeeded() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try writeWideMargins(to: source, size: 3_000, art: 300)
            // A tile is small, and there are many of them: less than the source has will do.
            let tiny = dir.appendingPathComponent("tiny.png")
            try writeWideMargins(to: tiny, size: 3_000, art: 100)
            let enlarging = settings(canvas: 500, upscale: true)
            for (rules, side) in [(enlarging, 3_000), (enlarging.thumbnailRules(maxSide: 200), 2_400)] {
                #expect(CanvasRenderer.largerSide(
                    for: try CanvasRenderer.artwork(source: tiny, settings: rules), settings: rules) == side)
            }

            // Enough pixels already: the whole picture has to be shrunk to fit.
            let whole = settings(canvas: 500, upscale: false, trim: false)
            #expect(CanvasRenderer.largerSide(
                for: try CanvasRenderer.artwork(source: source, settings: whole), settings: whole) == nil)

            // Decoded in full the first time, so there is nothing to gain, enlarged or not.
            let small = dir.appendingPathComponent("small.png")
            try writeWideMargins(to: small, size: 1_000, art: 100)
            for upscale in [true, false] {
                let rules = settings(canvas: 500, upscale: upscale)
                #expect(CanvasRenderer.largerSide(
                    for: try CanvasRenderer.artwork(source: small, settings: rules), settings: rules) == nil)
            }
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
