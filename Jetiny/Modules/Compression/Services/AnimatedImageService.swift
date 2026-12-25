import Foundation
import CoreGraphics
import ImageIO

/// Animated GIF, WebP and PNG in, GIF or animated WebP out.
///
/// The frames come from ImageIO already composited to full size, and each
/// keeps the delay and the loop count the source file declared — unlike a video,
/// there is no frame rate to sample at.
actor AnimatedImageService {

    func convert(
        sourceURL: URL,
        settings: CompressionSettings,
        progressHandler: @Sendable (Double) -> Void
    ) async throws -> ProcessingResult {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ProcessingFailure.cannotReadImage
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else { throw ProcessingFailure.cannotDecodeImage }
        let framesToRead = min(frameCount, AnimationOutput.maxFrames)

        let outputDir = settings.outputDirectoryURL ?? sourceURL.deletingLastPathComponent()
        guard FileService.isWritable(outputDir) else {
            throw ProcessingFailure.outputDirectoryNotWritable
        }

        let format = settings.outputVideoFormat
        let reservation = try OutputPath.reserve(
            for: sourceURL,
            format: format.fileExtension,
            outputDirectory: settings.outputDirectoryURL,
            addsSuffix: settings.addsNameSuffix
        )
        defer { reservation.release() }
        let outputURL = reservation.url
        let tempURL = FileService.tempDirectory.appendingPathComponent(UUID().uuidString + "." + format.fileExtension)

        let sink = try AnimationOutput.makeSink(
            format: format,
            url: tempURL,
            frameCapacity: framesToRead,
            loopCount: Self.loopCount(of: source),
            quality: settings.animationQuality
        )

        var framesAdded = 0
        do {
            for index in 0..<framesToRead {
                // Stopping is safe at any point: nothing has reached the user's folder yet.
                try Task.checkCancellation()

                // Same guard as video: a GIF destination holds every frame until it
                // finalizes. Stopping early is reported through `frameCoverage`.
                if sink.buffersAllFrames && index > 0 && index % 50 == 0
                    && ProcessMemory.usedBytes() > AnimationOutput.maxBufferedBytes {
                    break
                }
                try autoreleasepool {
                    guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { return }
                    let sized = Self.fitted(frame, maxWidth: settings.videoMaxWidth, drawn: sink.buffersAllFrames)
                    try sink.add(sized, delay: Self.delay(of: source, at: index))
                    framesAdded += 1
                }
                progressHandler(Double(index + 1) / Double(framesToRead))
            }
            guard framesAdded > 0 else { throw ProcessingFailure.cannotDecodeImage }
            try Task.checkCancellation()
            try sink.finish()
            try Task.checkCancellation()
        } catch {
            FileService.removeUnfinished(tempURL)
            throw error
        }

        try FileManager.default.moveItem(at: tempURL, to: outputURL)

        let originalSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? 0
        let outputSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int64) ?? 0

        return ProcessingResult(
            outputURL: outputURL,
            originalSize: originalSize,
            compressedSize: outputSize,
            // Against the source's own frame count, so the frame ceiling, the
            // memory guard and undecodable frames all show up as missing frames.
            frameCoverage: FrameCoverage(expected: frameCount, produced: framesAdded)
        )
    }

    // MARK: - Source properties

    /// The container dictionaries ImageIO reports animation timing in, with the
    /// clamped and unclamped delay keys of each.
    private static let timingKeys: [(dictionary: CFString, delay: CFString, unclampedDelay: CFString, loopCount: CFString)] = [
        (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFDelayTime, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFLoopCount),
        (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPDelayTime, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPLoopCount),
        (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGDelayTime, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGLoopCount),
    ]

    /// How long frame `index` stays on screen, in seconds.
    ///
    /// The clamped value is preferred because it is what browsers play: a GIF that
    /// declares 0 or 0.01 s per frame is shown at 0.1 s everywhere, and copying the
    /// raw value would make the converted file run several times faster.
    static func delay(of source: CGImageSource, at index: Int) -> Double {
        let fallback = 0.1
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return fallback
        }
        for keys in timingKeys {
            guard let timing = properties[keys.dictionary] as? [CFString: Any] else { continue }
            let value = (timing[keys.delay] as? Double) ?? (timing[keys.unclampedDelay] as? Double) ?? 0
            return value > 0 ? value : fallback
        }
        return fallback
    }

    /// Loop count as declared by the file; 0 (forever) when it declares none.
    static func loopCount(of source: CGImageSource) -> Int {
        guard let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] else { return 0 }
        for keys in timingKeys {
            if let container = properties[keys.dictionary] as? [CFString: Any],
               let count = container[keys.loopCount] as? Int {
                return count
            }
        }
        return 0
    }

    /// The frame scaled down to `maxWidth`, keeping its aspect ratio. Never scales up.
    ///
    /// - Parameter drawn: also draw a frame that keeps its size. ImageIO works a frame
    ///   out only when its pixels are read, starting from the first one of the file, and
    ///   its GIF writer reads them last to first. Handed over as they are, 100 frames
    ///   took 40 seconds to write and 50 took 11.
    private static func fitted(_ frame: CGImage, maxWidth: Int?, drawn: Bool) -> CGImage {
        var width = frame.width, height = frame.height
        if let maxWidth, maxWidth > 0, width > maxWidth {
            height = max(Int((Double(height) * Double(maxWidth) / Double(width)).rounded()), 1)
            width = maxWidth
        } else if !drawn {
            return frame
        }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return frame }
        context.interpolationQuality = .high
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? frame
    }
}
