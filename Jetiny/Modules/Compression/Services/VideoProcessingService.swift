import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

actor VideoProcessingService {

    /// Get video duration in seconds
    static func videoDuration(url: URL) async -> TimeInterval {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return 0 }
        return CMTimeGetSeconds(duration)
    }

    /// Sample the video at the chosen frame rate into a GIF or an animated WebP.
    func convert(
        sourceURL: URL,
        settings: CompressionSettings,
        progressHandler: @Sendable (Double) -> Void
    ) async throws -> ProcessingResult {
        let asset = AVURLAsset(url: sourceURL)

        guard let duration = try? await asset.load(.duration) else {
            throw ProcessingFailure.cannotLoadVideo
        }

        let durationSeconds = CMTimeGetSeconds(duration)
        guard durationSeconds > 0 else { throw ProcessingFailure.cannotLoadVideo }

        let fps = settings.frameRate
        // What the whole video needs, and what we will actually attempt. These
        // differ once the ceiling bites, and the difference is exactly what the
        // user has to be told about — the loop's time axis is `i / fps`, so the
        // frames beyond the ceiling are not sampled more sparsely, they are the
        // end of the video and they are simply absent.
        let requestedFrames = max(Int(durationSeconds * fps), 1)
        let totalFrames = min(requestedFrames, AnimationOutput.maxFrames)

        // Configure image generator
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        if let maxWidth = settings.videoMaxWidth, maxWidth > 0 {
            generator.maximumSize = CGSize(width: CGFloat(maxWidth), height: CGFloat(maxWidth))
        }

        // Prepare output paths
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

        // Videos loop forever, as GIFs made from them always have
        let sink = try AnimationOutput.makeSink(
            format: format,
            url: tempURL,
            frameCapacity: totalFrames,
            loopCount: 0,
            quality: settings.animationQuality
        )

        let frameDelay = 1.0 / fps

        // A long video takes far longer than anyone waits after pressing Cancel.
        // Stopping is safe: nothing has reached the user's folder yet.
        func stopIfCancelled() throws {
            guard Task.isCancelled else { return }
            FileService.removeUnfinished(tempURL)
            throw CancellationError()
        }

        // All the times are handed over at once, so the video is decoded in one go.
        // Asking for one frame after another starts over at a keyframe each time,
        // which took most of the conversion.
        let times = (0..<totalFrames).map { CMTime(seconds: Double($0) / fps, preferredTimescale: 600) }
        var extraction = generator.images(for: times).makeAsyncIterator()
        defer { generator.cancelAllCGImageGeneration() }

        // Add frames one by one with memory monitoring
        var framesAdded = 0
        for (i, time) in times.enumerated() {
            try stopIfCancelled()

            // Check memory pressure every 50 frames — a GIF destination
            // retains all added frames until finalization
            if sink.buffersAllFrames && i > 0 && i % 50 == 0 {
                let memoryUsed = ProcessMemory.usedBytes()
                if memoryUsed > AnimationOutput.maxBufferedBytes {
                    // Stop adding frames to prevent OOM on low-memory systems
                    break
                }
            }

            // Now and then a frame of a large video cannot be decoded this way, but can
            // when asked for by itself. Checking the time keeps the frames in the order
            // they play, whatever order they arrive in.
            let extracted = await extraction.next()
            let cgImage: CGImage
            if let extracted, extracted.requestedTime == time, let image = try? extracted.image {
                cgImage = image
            } else if let image = try? await generator.image(at: time).image {
                cgImage = image
            } else {
                continue // Skip frames that fail to extract
            }
            do {
                try sink.add(cgImage, delay: frameDelay)
                framesAdded += 1
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                throw error
            }

            progressHandler(Double(i + 1) / Double(totalFrames))
        }

        // Cancelling makes the frame being extracted fail, which may be the last one.
        try stopIfCancelled()

        guard framesAdded > 0 else {
            try? FileManager.default.removeItem(at: tempURL)
            throw ProcessingFailure.noFramesExtracted
        }

        do {
            try sink.finish()
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }

        // Atomic move to final location
        try FileManager.default.moveItem(at: tempURL, to: outputURL)

        // Build result
        let originalSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? 0
        let outputSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int64) ?? 0

        return ProcessingResult(
            outputURL: outputURL,
            originalSize: originalSize,
            compressedSize: outputSize,
            // Measured against the whole video, not against the capped target:
            // the ceiling is one of the things being reported, so comparing
            // against it would report success for exactly the case that needs
            // telling. Also covers the memory guard's early `break` and any
            // individual frames that failed to extract.
            frameCoverage: FrameCoverage(expected: requestedFrames, produced: framesAdded)
        )
    }
}
