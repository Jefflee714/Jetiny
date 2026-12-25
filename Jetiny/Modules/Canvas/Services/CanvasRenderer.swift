import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Turns one source image into one fixed-size canvas file.
///
/// The order is fixed and the reasons are not obvious, so: **load → find the
/// artwork → crop to it → place → draw → encode → write**.
///
/// Finding the artwork has to come before placing, because the padding setting
/// is measured from the artwork, not from whatever margins the source
/// file happened to ship with. Cropping has to come before drawing, because the
/// placement was computed for the cropped size.
struct CanvasRenderer {

    /// What one successful render produced.
    struct Output {
        let url: URL
        let canvasSize: CGSize
        let placement: CanvasLayout.Placement
        let byteSize: Int64

        /// Greater than 1 means the source was enlarged. Kept so the UI can say
        /// so if it ever wants to; nothing depends on it.
        var upscaleFactor: Double { max(1, placement.scale) }
    }

    // MARK: - Working resolution

    /// How much more resolution to decode than the output needs, to leave room
    /// for a source that is mostly its own padding.
    private static let resolutionHeadroom = 3

    /// Ceiling on the decoded size. The bounds scan materialises an RGBA buffer
    /// of this dimension squared — 4096 is 64 MB, and the target machine has 8 GB.
    private static let maxWorkingDimension = 4096

    /// The same for the grid, which decodes several at a time while the user is looking.
    /// Plenty for a tile of 200 pixels; at 4096 thirty small logos in large pictures
    /// took 1.5 GB instead of 150 MB.
    private static let maxThumbnailDimension = 2400

    static func workingPixelSize(for settings: CanvasSettings) -> Int {
        let longest = Int(max(settings.outputSize.width, settings.outputSize.height))
        return min(longest * resolutionHeadroom, maxWorkingDimension)
    }

    /// The size to decode the source to instead, when the layout shows `artwork` larger
    /// than it was decoded; `nil` when there are pixels enough.
    ///
    /// The headroom above is not enough for a source that is mostly margin: a 300 px logo
    /// in a 3000 px picture is left with 150, and comes out soft when it is shown at its
    /// own size or enlarged from there.
    ///
    /// Doubled rather than exact, so that dragging the padding mostly asks for the same
    /// size again, which the cache then has.
    static func largerSide(
        for artwork: CanvasArtwork,
        settings: CanvasSettings,
        override: ItemOverride = .none
    ) -> Int? {
        let most = min(artwork.sourceSide, settings.isThumbnail ? maxThumbnailDimension : maxWorkingDimension)
        guard artwork.decodedSide < most else { return nil }

        let shown = placement(of: artwork, settings: settings, override: override).scale
        let wanted = Double(artwork.decodedSide) * shown
        var side = artwork.decodedSide
        while Double(side) < wanted, side < most { side *= 2 }
        return side > artwork.decodedSide ? min(side, most) : nil
    }

    // MARK: - Render

    /// Everything up to but not including the file system.
    ///
    /// Split out so the preview can run the *same* pipeline as the real thing.
    /// A preview computed by a second, simpler code path is a preview that lies —
    /// and here it would lie about exactly the thing being judged by eye.
    static func makeImage(
        source: URL,
        settings: CanvasSettings,
        override: ItemOverride = .none
    ) throws -> (image: CGImage, placement: CanvasLayout.Placement) {
        var artwork = try artwork(source: source, settings: settings, override: override)
        if let side = largerSide(for: artwork, settings: settings, override: override) {
            artwork = try Self.artwork(source: source, settings: settings, override: override, side: side)
        }
        return try place(artwork: artwork, settings: settings, override: override)
    }

    /// The expensive half: read the file, decode at working resolution, and
    /// reduce it to the artwork itself.
    ///
    /// Split out so it can be cached. Nothing here depends on canvas size,
    /// padding, alignment, background or the per-image nudges — which is exactly
    /// why caching it makes dragging those controls cheap. See
    /// `CanvasArtworkCache`.
    ///
    /// - Parameter side: the size to decode to instead of the working resolution, as
    ///   given by `largerSide`.
    static func artwork(
        source: URL,
        settings: CanvasSettings,
        override: ItemOverride = .none,
        side: Int? = nil
    ) throws -> CanvasArtwork {
        guard let working = CGImage.thumbnail(
            from: source,
            maxPixelSize: side ?? workingPixelSize(for: settings)
        ) else {
            throw CanvasFailure.cannotReadImage
        }
        let decodedSide = max(working.width, working.height)
        var image = try crop(working, settings: settings, override: override)
        // A crop keeps everything it was cut from in memory: up to 64 MB here, for a
        // logo of a few hundred pixels that the cache may hold on to.
        if side != nil { image = copy(of: image) ?? image }
        return CanvasArtwork(
            image: image,
            sourceSide: longestSide(of: source) ?? decodedSide,
            decodedSide: decodedSide
        )
    }

    private static func copy(of image: CGImage) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context?.makeImage()
    }

    private static func longestSide(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    /// The cheap half: work out where the artwork goes and draw it.
    static func place(
        artwork: CanvasArtwork,
        settings: CanvasSettings,
        override: ItemOverride = .none
    ) throws -> (image: CGImage, placement: CanvasLayout.Placement) {
        let canvas = settings.outputSize
        let placement = placement(of: artwork, settings: settings, override: override)

        guard !placement.isDegenerate else { throw CanvasFailure.noArtworkFound }

        guard let composed = compose(
            artwork: artwork.image,
            placement: placement,
            canvas: canvas,
            background: settings.background
        ) else {
            throw CanvasFailure.cannotCreateContext
        }

        return (composed, placement)
    }

    private static func placement(
        of artwork: CanvasArtwork,
        settings: CanvasSettings,
        override: ItemOverride = .none
    ) -> CanvasLayout.Placement {
        CanvasLayout.place(
            content: CGSize(width: artwork.image.width, height: artwork.image.height),
            in: settings.outputSize,
            padding: settings.outputPadding,
            alignment: settings.alignment,
            allowUpscale: settings.allowUpscale,
            ownSizeScale: settings.ownSizeScale(
                sourceSide: artwork.sourceSide, decodedSide: artwork.decodedSide
            ),
            // Converted, not raw: the nudges are in canvas pixels and the canvas
            // here may be a 2× export or a grid thumbnail. See `outputOverride`.
            override: settings.outputOverride(override)
        )
    }

    /// `makeImage`, but reusing previously decoded artwork when the file and the
    /// trim settings are unchanged.
    ///
    /// **Preview and grid only.** The real batch deliberately keeps using the
    /// uncached path: it renders at full output resolution, it runs once per
    /// file rather than once per keystroke, and it is the one that writes to the
    /// user's disk. There is nothing to gain there and a cache-key mistake would
    /// cost a wrong file.
    static func makeImageUsingCache(
        source: URL,
        settings: CanvasSettings,
        override: ItemOverride = .none
    ) async throws -> (image: CGImage, placement: CanvasLayout.Placement) {
        var artwork = try await cachedArtwork(source: source, settings: settings, override: override)
        if let side = largerSide(for: artwork, settings: settings, override: override) {
            artwork = try await cachedArtwork(source: source, settings: settings, override: override, side: side)
        }
        return try place(artwork: artwork, settings: settings, override: override)
    }

    private static func cachedArtwork(
        source: URL,
        settings: CanvasSettings,
        override: ItemOverride,
        side: Int? = nil
    ) async throws -> CanvasArtwork {
        let key = CanvasArtworkCache.Key(source: source, settings: settings, override: override)
        if let hit = await CanvasArtworkCache.shared.cached(key, side: side) { return hit }

        let decoded = try artwork(source: source, settings: settings, override: override, side: side)
        await CanvasArtworkCache.shared.store(decoded, for: key, side: side)
        return decoded
    }

    func render(
        source: URL,
        settings: CanvasSettings,
        override: ItemOverride = .none
    ) throws -> Output {
        let canvas = settings.outputSize
        let (composed, placement) = try Self.makeImage(
            source: source, settings: settings, override: override
        )

        let reservation = try OutputPath.reserve(
            for: source,
            format: "png",
            outputDirectory: settings.outputDirectoryURL
        )
        defer { reservation.release() }
        let destination = reservation.url
        try Self.write(composed, to: destination)

        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0

        return Output(
            url: destination,
            canvasSize: canvas,
            placement: placement,
            byteSize: Int64(size)
        )
    }

    // MARK: - Steps

    /// Reduce the image to just its artwork, if trimming is on.
    ///
    /// `CGImage.cropping(to:)` takes a top-left-origin rectangle, which is the
    /// same convention `ContentBounds` reports in — so the rectangle passes
    /// straight through with no flip. `CanvasRendererTests` pins that down,
    /// because getting it wrong crops the opposite edge and still produces a
    /// plausible-looking file.
    static func crop(
        _ image: CGImage,
        settings: CanvasSettings,
        override: ItemOverride
    ) throws -> CGImage {
        let shouldTrim = override.trimWhitespace ?? settings.trimWhitespace
        guard shouldTrim else { return image }

        guard let bounds = ContentBounds.detect(
            in: image,
            mode: settings.trimMode,
            tolerance: settings.trimTolerance
        ) else {
            throw CanvasFailure.noArtworkFound
        }

        // A source already cropped tight needs no work.
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard bounds != full else { return image }

        guard let cropped = image.cropping(to: bounds) else {
            throw CanvasFailure.cannotReadImage
        }
        return cropped
    }

    /// Draw the artwork onto a canvas-sized bitmap.
    ///
    /// Kept separate from the file handling so it can be asserted on pixel by
    /// pixel in tests — this is where a coordinate mistake would flip every
    /// output vertically.
    static func compose(
        artwork: CGImage,
        placement: CanvasLayout.Placement,
        canvas: CGSize,
        background: CanvasBackground
    ) -> CGImage? {
        let width = Int(canvas.width.rounded())
        let height = Int(canvas.height.rounded())
        guard width > 0, height > 0 else { return nil }

        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        if case .solid(let red, let green, let blue) = background {
            context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        }
        // `.transparent` needs nothing: a fresh context is already clear.

        context.interpolationQuality = .high

        // The placement is top-left origin; the context is bottom-left. This is
        // the one place that conversion happens.
        let rect = placement.rect
        let drawRect = CGRect(
            x: rect.minX,
            y: canvas.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        context.draw(artwork, in: drawRect)

        return context.makeImage()
    }

    /// Encode as PNG and put it in place atomically.
    ///
    /// Written to a scratch file first and then moved, so an interrupted run
    /// leaves nothing half-written in the user's folder. The scratch directory is
    /// this module's own — sharing one with another module means that module's
    /// cleanup can delete these files.
    static func write(_ image: CGImage, to destination: URL) throws {
        let scratch = tempDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try encode(image, to: scratch)

        do {
            try FileManager.default.moveItem(at: scratch, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw CanvasFailure.wrapping(error)
        }
    }

    /// Leaves either a complete PNG or nothing.
    ///
    /// When only the last few kilobytes do not fit on the disk, the system reports
    /// success all the same. What gives it away is that the end of the file is missing.
    static func encode(_ image: CGImage, to url: URL) throws {
        guard let sink = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw CanvasFailure.cannotEncodeImage
        }

        CGImageDestinationAddImage(sink, image, nil)
        guard CGImageDestinationFinalize(sink), isWhole(url) else {
            try? FileManager.default.removeItem(at: url)
            throw CanvasFailure.cannotEncodeImage
        }
    }

    /// Every PNG ends with the same eight bytes.
    private static func isWhole(_ png: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: png) else { return false }
        defer { try? file.close() }
        guard let length = try? file.seekToEnd(), length > 8,
              (try? file.seek(toOffset: length - 8)) != nil else { return false }
        return (try? file.readToEnd()) == Data("IEND".utf8) + [0xAE, 0x42, 0x60, 0x82]
    }

    // MARK: - Scratch space

    /// This module's own scratch directory. Deliberately not shared: another
    /// module's launch cleanup removes its whole directory tree.
    static var tempDirectory: URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JetinyCanvas", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Remove anything left behind by a previous launch.
    static func clearTempDirectory() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JetinyCanvas", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}
