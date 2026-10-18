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
    /// Be honest here — under-reporting cost is how an 8 GB machine runs out of memory.
    func cost(for item: MediaItem) -> ProcessingCost

    func process(
        _ item: MediaItem,
        settings: CompressionSettings,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> ProcessingResult
}

// MARK: - Images

struct ImageProcessor: MediaProcessor {
    private let service = ImageProcessingService()

    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        item.mediaType == .image
    }

    func cost(for item: MediaItem) -> ProcessingCost {
        // RAW decodes at 16 bits per component and needs far more memory per pixel
        // than its file size suggests, so it runs alone regardless of dimensions.
        if let utType = UTType(filenameExtension: item.url.pathExtension),
           utType.conforms(to: .rawImage) {
            return .exclusive
        }
        if item.megapixels > 30 { return .exclusive }
        if item.megapixels > 10 { return .heavy }
        return .light
    }

    func process(
        _ item: MediaItem,
        settings: CompressionSettings,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> ProcessingResult {
        try await service.processImage(sourceURL: item.url, settings: settings, progressHandler: progress)
    }
}

// MARK: - Video

struct VideoProcessor: MediaProcessor {
    private let service = VideoProcessingService()

    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        item.mediaType == .video
    }

    func cost(for item: MediaItem) -> ProcessingCost {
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
    private let service = AnimatedImageService()

    func canHandle(_ item: MediaItem, settings: CompressionSettings) -> Bool {
        item.mediaType == .animation
    }

    func cost(for item: MediaItem) -> ProcessingCost {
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
