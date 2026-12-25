import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// One kind of media this module knows how to process.
///
/// Adding a format means adding a conformance and one entry in
/// `CompressionBatchService.processors`. Nothing in `Core/` changes, and the
/// scheduler never learns what the new type is.
protocol MediaProcessor: Sendable {
    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool

    /// Declared to the scheduler so it can pick a concurrency limit.
    /// Too low a cost lets too many run at once, and an 8 GB machine runs out of memory.
    func cost(for item: MediaItem, settings: CompressionSettings) -> ProcessingCost

    func process(
        _ item: MediaItem,
        settings: CompressionSettings,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> ProcessingResult
}

// MARK: - Images

struct ImageProcessor: MediaProcessor {
    /// For the images that are not worth overlapping. The service is an actor and
    /// converting an image never suspends, so everything sent to this one instance
    /// is taken strictly one after another, however many the scheduler starts.
    private let oneAtATime = ImageProcessingService()

    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        item.mediaType == .image
    }

    /// Whether the preview may convert this image at full size just to learn how
    /// large the result is. Not for one that has to run alone: that is seconds of
    /// work and a great deal of memory for a number.
    func canMeasureOutputSize(of item: MediaItem, settings: CompressionSettings) -> Bool {
        cost(for: item, settings: settings) != .exclusive
    }

    func cost(for item: MediaItem, settings: CompressionSettings) -> ProcessingCost {
        // RAW decodes at 16 bits per component and needs far more memory per pixel
        // than its file size suggests, so it runs alone regardless of dimensions.
        if let utType = UTType(filenameExtension: item.url.pathExtension),
           utType.conforms(to: .rawImage) {
            return .exclusive
        }
        let megapixels = item.isSVG ? Self.svgMegapixels(settings) : item.megapixels
        if megapixels > 30 { return .exclusive }
        if megapixels > 10 { return .heavy }
        return .light
    }

    /// An SVG is as large as it is asked to be. Its proportions are not known until
    /// it is drawn, so this counts a square.
    private static func svgMegapixels(_ settings: CompressionSettings) -> Double {
        let side = settings.svgTargets.map { target in
            switch target {
            case .width(let side), .box(let side): side
            }
        }.max() ?? 0
        return Double(side * side) / 1_000_000
    }

    /// An SVG drawn at the sizes these settings call for; `nil` for any other image,
    /// which the service opens by itself.
    ///
    /// Done before the service is involved because it means waiting for WebKit, and
    /// the service relies on never being interrupted.
    static func drawings(for url: URL, settings: CompressionSettings) async throws -> [CGImage]? {
        guard url.isSVG else { return nil }
        guard !settings.svgTargets.isEmpty else { throw ProcessingFailure.noIconSizeFits }
        return try await SVGRenderer.shared.draw(url, at: settings.svgTargets)
    }

    func process(
        _ item: MediaItem,
        settings: CompressionSettings,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> ProcessingResult {
        let drawings = try await Self.drawings(for: item.url, settings: settings)
        // A service of its own is what lets an image overlap with the others.
        let service = isWorthOverlapping(item, settings: settings)
            ? ImageProcessingService()
            : oneAtATime
        return try await service.processImage(
            sourceURL: item.url, drawings: drawings, settings: settings, progressHandler: progress
        )
    }

    /// Whether converting several of these at once pays for the memory it takes.
    ///
    /// The system's HEIC and AVIF encoders already spread one image over several
    /// cores, and hold on to a lot of memory while they do. Measured against one
    /// at a time: four 10 MP images to AVIF are 1.2× as fast for 1.1 GB instead of
    /// 350 MB, two 28 MP ones to HEIC 1.4× for 870 MB. JPEG, PNG and WebP gain
    /// about 3× at 10 MP and stay near 500 MB, HEIC up to 10 MP 1.7× at 600 MB.
    private func isWorthOverlapping(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        switch settings.outputImageFormat {
        case .jpeg, .png, .webp, .ico: true
        case .heic: cost(for: item, settings: settings) == .light
        case .avif: false
        }
    }
}

// MARK: - Video

struct VideoProcessor: MediaProcessor {
    private let service = VideoProcessingService()

    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        item.mediaType == .video
    }

    func cost(for item: MediaItem, settings: CompressionSettings) -> ProcessingCost {
        // GIF encoding buffers every frame until finalization, so a video is
        // always heavy no matter how small the source file is.
        .heavy
    }

    func process(
        _ item: MediaItem,
        settings: CompressionSettings,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> ProcessingResult {
        try await service.convert(sourceURL: item.url, settings: settings, progressHandler: progress)
    }
}

// MARK: - Animated images

struct AnimationProcessor: MediaProcessor {
    /// Shared on purpose, unlike the still images above: one actor means one
    /// animation at a time, and a GIF being written holds every frame in memory.
    private let service = AnimatedImageService()

    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        item.mediaType == .animation
    }

    func cost(for item: MediaItem, settings: CompressionSettings) -> ProcessingCost {
        // The WebP animation encoder peaks near 45 MB per megapixel of frame
        // (measured: 2000² 191 MB, 4000² 726 MB, 8000² 2.9 GB). Past 8 MP two of
        // these side by side would not leave room on an 8 GB machine, so they run
        // alone. Below that, never light either: GIF output buffers every frame
        // until it finishes, same as video.
        item.megapixels > 8 ? .exclusive : .heavy
    }

    func process(
        _ item: MediaItem,
        settings: CompressionSettings,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> ProcessingResult {
        try await service.convert(sourceURL: item.url, settings: settings, progressHandler: progress)
    }
}
