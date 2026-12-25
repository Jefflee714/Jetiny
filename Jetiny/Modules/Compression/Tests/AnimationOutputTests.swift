import Testing
import Foundation
import CoreGraphics
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
@testable import Jetiny

/// End-to-end checks for the animation outputs and the new still formats.
///
/// These encode real files and decode them again with ImageIO. Until now this
/// module's encoding pipeline had no tests at all — the only ones covered error
/// messages — so "it builds" was the strongest claim anyone could make about it.
struct AnimationOutputTests {

    // MARK: - Fixtures

    private struct FixtureError: Error {}

    private static let colors: [(red: CGFloat, green: CGFloat, blue: CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]

    private static func solidImage(
        width: Int = 40,
        height: Int = 30,
        color: (red: CGFloat, green: CGFloat, blue: CGFloat),
        alpha: CGFloat = 1
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: color.red, green: color.green, blue: color.blue, alpha: alpha)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private static func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jetiny-animation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// An animated GIF written by ImageIO, one solid colour per frame.
    private static func writeGIF(to url: URL, delays: [Double], loopCount: Int, width: Int = 40, height: Int = 30) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, delays.count, nil
        ) else { throw FixtureError() }
        let fileProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        for (index, delay) in delays.enumerated() {
            let frameProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
            CGImageDestinationAddImage(
                destination,
                solidImage(width: width, height: height, color: colors[index % colors.count]),
                frameProperties as CFDictionary
            )
        }
        guard CGImageDestinationFinalize(destination) else { throw FixtureError() }
    }

    /// An H.264 movie whose every frame has a different colour, so no two sampled
    /// frames are identical (the WebP encoder would merge identical neighbours).
    private static func writeVideo(to url: URL, frameCount: Int, fps: Int32, size: Int = 64) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size,
            AVVideoHeightKey: size,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: size,
            kCVPixelBufferHeightKey as String: size,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FixtureError() }
        writer.startSession(atSourceTime: .zero)

        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, size, size, kCVPixelFormatType_32ARGB, nil, &buffer)
            guard let buffer else { throw FixtureError() }
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let level = UInt8(index * 255 / max(frameCount - 1, 1))
            for y in 0..<size {
                for x in 0..<size {
                    let pixel = base + y * bytesPerRow + x * 4
                    pixel[0] = 255                  // A
                    pixel[1] = level                // R
                    pixel[2] = 255 - level          // G
                    pixel[3] = UInt8(x * 4 & 255)   // B
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) else {
                throw writer.error ?? FixtureError()
            }
        }
        // Without an explicit end the movie would stop at the last frame's start,
        // one frame short of `frameCount / fps` seconds.
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frameCount), timescale: fps))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FixtureError() }
    }

    // MARK: - Decoding

    private struct Decoded {
        let typeIdentifier: String?
        let frameCount: Int
        let width: Int
        let height: Int
        let delays: [Double]
        let loopCount: Int?
        /// RGBA of each frame's centre pixel.
        let centres: [[UInt8]]
    }

    private static func decode(_ url: URL, timing: CFString, delay: CFString, loop: CFString) throws -> Decoded {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw FixtureError() }
        let count = CGImageSourceGetCount(source)
        var delays: [Double] = []
        var centres: [[UInt8]] = []
        var width = 0
        var height = 0
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let frameTiming = properties?[timing] as? [CFString: Any]
            delays.append(frameTiming?[delay] as? Double ?? -1)
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw FixtureError() }
            width = frame.width
            height = frame.height
            centres.append(centrePixel(of: frame))
        }
        let fileProperties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let loopCount = (fileProperties?[timing] as? [CFString: Any])?[loop] as? Int
        return Decoded(
            typeIdentifier: CGImageSourceGetType(source) as String?,
            frameCount: count, width: width, height: height,
            delays: delays, loopCount: loopCount, centres: centres
        )
    }

    private static func decodeWebP(_ url: URL) throws -> Decoded {
        try decode(url, timing: kCGImagePropertyWebPDictionary, delay: kCGImagePropertyWebPDelayTime, loop: kCGImagePropertyWebPLoopCount)
    }

    /// The delays as the file holds them, in hundredths of a second. The system
    /// reports very short ones the way a browser would play them.
    private static func rawGIFDelays(_ url: URL) throws -> [Int] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw FixtureError() }
        return (0..<CGImageSourceGetCount(source)).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let timing = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return Int(((timing?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? -1) * 100).rounded())
        }
    }

    private static func decodeGIF(_ url: URL) throws -> Decoded {
        try decode(url, timing: kCGImagePropertyGIFDictionary, delay: kCGImagePropertyGIFDelayTime, loop: kCGImagePropertyGIFLoopCount)
    }

    private static func centrePixel(of image: CGImage) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        }
        return pixel
    }

    /// Unfinished files of this format that appeared after `before` was taken and stay.
    /// Other tests convert at the same time, and theirs are gone within seconds.
    private static func leftInScratch(since before: Set<String>, format: OutputVideoFormat) async throws -> Set<String> {
        func present() throws -> Set<String> {
            try Set(FileManager.default.contentsOfDirectory(atPath: FileService.tempDirectory.path))
        }
        var left = try present().subtracting(before).filter { $0.contains(".\(format.fileExtension)") }
        for _ in 0..<100 where !left.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
            left.formIntersection(try present())
        }
        return left
    }

    /// The channel (0 = red, 1 = green, 2 = blue) that clearly dominates, or nil.
    private static func dominantChannel(_ rgba: [UInt8]) -> Int? {
        let rgb = Array(rgba.prefix(3))
        guard let top = rgb.max(), top > 180, rgb.filter({ $0 > 80 }).count == 1 else { return nil }
        return rgb.firstIndex(of: top)
    }

    private static func expectClose(_ actual: [Double], _ expected: [Double], tolerance: Double = 0.011,
                                     sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(actual.count == expected.count, sourceLocation: sourceLocation)
        for (a, e) in zip(actual, expected) {
            #expect(abs(a - e) <= tolerance, "delay \(a) ≠ \(e)", sourceLocation: sourceLocation)
        }
    }
}

// MARK: - Sinks

extension AnimationOutputTests {

    @Test("Animated WebP keeps every frame, its timing and its loop count")
    func webpSinkRoundTrip() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("out.webp")

        let sink = try WebPAnimationSink(url: url, quality: 80, loopCount: 3)
        let delays = [0.1, 0.25, 0.5]
        for (index, delay) in delays.enumerated() {
            try sink.add(Self.solidImage(color: Self.colors[index]), delay: delay)
        }
        try sink.finish()

        let decoded = try Self.decodeWebP(url)
        #expect(decoded.typeIdentifier == UTType.webP.identifier)
        #expect(decoded.frameCount == 3)
        #expect(decoded.width == 40 && decoded.height == 30)
        Self.expectClose(decoded.delays, delays)
        #expect(decoded.loopCount == 3)
        // Frames in order: red, green, blue — not shuffled, not all the first frame.
        #expect(decoded.centres.map(Self.dominantChannel) == [0, 1, 2])
    }

    @Test("GIF sink writes every frame with its delay")
    func gifSinkRoundTrip() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("out.gif")

        let sink = try GIFSink(url: url, frameCapacity: 3, loopCount: 0)
        let delays = [0.2, 0.3, 0.4]
        for (index, delay) in delays.enumerated() {
            try sink.add(Self.solidImage(color: Self.colors[index]), delay: delay)
        }
        try sink.finish()

        let decoded = try Self.decodeGIF(url)
        #expect(decoded.frameCount == 3)
        Self.expectClose(decoded.delays, delays)
        #expect(decoded.centres.map(Self.dominantChannel) == [0, 1, 2])
    }

    @Test("Finishing a sink that never received a frame fails instead of writing an empty file")
    func emptySinksThrow() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let webp = try WebPAnimationSink(url: dir.appendingPathComponent("empty.webp"), quality: 80, loopCount: 0)
        #expect(throws: ProcessingFailure.noFramesExtracted) { try webp.finish() }
        let gif = try GIFSink(url: dir.appendingPathComponent("empty.gif"), frameCapacity: 1, loopCount: 0)
        #expect(throws: ProcessingFailure.noFramesExtracted) { try gif.finish() }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("empty.webp").path))
    }

    @Test("Half-transparent pixels reach libwebp with straight, not premultiplied, alpha")
    func straightAlpha() throws {
        // Stored premultiplied as roughly (100, 50, 25, 128); libwebp must see (200, 100, 50, 128).
        let image = Self.solidImage(width: 4, height: 4, color: (200.0 / 255, 100.0 / 255, 50.0 / 255), alpha: 128.0 / 255)
        let pixels = try WebPAnimationSink.straightRGBA(image, width: 4, height: 4)
        let first = Array(pixels.prefix(4)).map(Int.init)
        #expect(abs(first[0] - 200) <= 3 && abs(first[1] - 100) <= 3 && abs(first[2] - 50) <= 3)
        #expect(abs(first[3] - 128) <= 1)
    }
}

// MARK: - Detection and end-to-end conversion

extension AnimationOutputTests {

    @Test("A GIF plays at the speed asked for, whatever the frame rate", arguments: [30, 24, 15, 7, 1])
    func gifKeepsItsSpeed(fps: Int) throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("speed.gif")

        let sink = try GIFSink(url: url, frameCapacity: fps * 4, loopCount: 0)
        for index in 0..<fps * 4 {
            try sink.add(Self.solidImage(color: Self.colors[index % 3]), delay: 1 / Double(fps))
        }
        try sink.finish()

        let delays = try Self.decodeGIF(url).delays
        #expect(delays.count == fps * 4)
        #expect(abs(delays.reduce(0, +) - 4) <= 0.0101, "\(delays.reduce(0, +)) seconds")
        #expect(delays.allSatisfy { abs($0 - 1 / Double(fps)) <= 0.0101 })
    }

    @Test("Very short frames are not evened out into ones that browsers slow down")
    func gifFramesStayPlayable() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("short.gif")

        let delays = Array(repeating: 0.015, count: 20) + [1, 0.01]
        let sink = try GIFSink(url: url, frameCapacity: delays.count, loopCount: 0)
        for (index, delay) in delays.enumerated() {
            try sink.add(Self.solidImage(color: Self.colors[index % 3]), delay: delay)
        }
        try sink.finish()

        let written = try Self.rawGIFDelays(url)
        #expect(written.prefix(20).allSatisfy { $0 == 2 }, "\(written)")
        // The short ones ran over, but a long frame does not pay for all of them.
        #expect(written[20] >= 99, "\(written)")
        #expect(written[21] == 1, "\(written)")
    }

    @Test("A multi-frame GIF is an animation; a single-frame GIF stays a still")
    func animationDetection() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let animated = dir.appendingPathComponent("moving.gif")
        let still = dir.appendingPathComponent("still.gif")
        try Self.writeGIF(to: animated, delays: [0.1, 0.1, 0.1], loopCount: 0)
        try Self.writeGIF(to: still, delays: [0.1], loopCount: 0)

        let animatedItem = MediaItem(url: animated)
        #expect(animatedItem.mediaType == .animation)
        #expect(animatedItem.frameCount == 3)
        #expect(animatedItem.pixelWidth == 40)

        let stillItem = MediaItem(url: still)
        #expect(stillItem.mediaType == .image)
        #expect(stillItem.frameCount == 1)
    }

    @Test("An animated GIF converts to animated WebP with its own timing and loop count, source untouched")
    func gifToWebP() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.gif")
        try Self.writeGIF(to: source, delays: [0.1, 0.5, 0.2], loopCount: 2)
        let sourceBytes = try Data(contentsOf: source)

        var settings = CompressionSettings()
        settings.outputVideoFormat = .animatedWebP
        settings.outputDirectoryURL = dir
        let result = try await AnimatedImageService().convert(sourceURL: source, settings: settings, progressHandler: { _ in })

        #expect(result.outputURL.lastPathComponent == "clip_jetiny.webp")
        #expect(result.frameCoverage == FrameCoverage(expected: 3, produced: 3))
        let decoded = try Self.decodeWebP(result.outputURL)
        #expect(decoded.frameCount == 3)
        Self.expectClose(decoded.delays, [0.1, 0.5, 0.2])
        #expect(decoded.loopCount == 2)
        #expect(decoded.centres.map(Self.dominantChannel) == [0, 1, 2])
        #expect(try Data(contentsOf: source) == sourceBytes)
    }

    @Test("An animated GIF re-encodes to a smaller GIF when GIF and a max width are chosen")
    func gifToSmallerGIF() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.gif")
        try Self.writeGIF(to: source, delays: [0.1, 0.2, 0.3], loopCount: 0)

        var settings = CompressionSettings()
        settings.outputVideoFormat = .gif
        settings.videoMaxWidth = 20
        settings.outputDirectoryURL = dir
        let result = try await AnimatedImageService().convert(sourceURL: source, settings: settings, progressHandler: { _ in })

        #expect(result.outputURL.lastPathComponent == "clip_jetiny.gif")
        let decoded = try Self.decodeGIF(result.outputURL)
        #expect(decoded.frameCount == 3)
        #expect(decoded.width == 20 && decoded.height == 15)
        Self.expectClose(decoded.delays, [0.1, 0.2, 0.3])
    }

    /// ImageIO's GIF writer reads the frames last to first, and works out one that has
    /// not been drawn yet from the first frame on: time grew with the square of the
    /// number of frames, to minutes for a GIF of ordinary length.
    @Test("A long animated GIF converts to GIF without the time running away")
    func longGIFToGIF() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("long.gif")
        try Self.writeGIF(to: source, delays: Array(repeating: 0.1, count: 120), loopCount: 0, width: 640, height: 480)

        var settings = CompressionSettings()
        settings.outputVideoFormat = .gif
        settings.outputDirectoryURL = dir
        let started = ContinuousClock.now
        let result = try await AnimatedImageService().convert(sourceURL: source, settings: settings, progressHandler: { _ in })
        let elapsed = ContinuousClock.now - started

        #expect(result.frameCoverage == FrameCoverage(expected: 120, produced: 120))
        #expect(elapsed < .seconds(5), "took \(elapsed)")
        let decoded = try Self.decodeGIF(result.outputURL)
        #expect(decoded.width == 640 && decoded.height == 480)
        #expect(decoded.centres.map(Self.dominantChannel) == (0..<120).map { $0 % 3 })
    }

    @Test("A video converts to animated WebP at the chosen frame rate")
    func videoToWebP() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.mp4")
        try await Self.writeVideo(to: source, frameCount: 20, fps: 10)   // 2 seconds

        var settings = CompressionSettings()
        settings.outputVideoFormat = .animatedWebP
        settings.frameRate = 5
        settings.outputDirectoryURL = dir
        let result = try await VideoProcessingService().convert(sourceURL: source, settings: settings, progressHandler: { _ in })

        #expect(result.outputURL.lastPathComponent == "clip_jetiny.webp")
        #expect(result.frameCoverage == FrameCoverage(expected: 10, produced: 10))
        let decoded = try Self.decodeWebP(result.outputURL)
        #expect(decoded.frameCount == 10)
        #expect(decoded.width == 64 && decoded.height == 64)
        Self.expectClose(decoded.delays, Array(repeating: 0.2, count: 10))
    }

    @Test("Every sampled frame of a video is there, in the order it plays", arguments: OutputVideoFormat.allCases)
    func videoFramesInOrder(format: OutputVideoFormat) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.mp4")
        try await Self.writeVideo(to: source, frameCount: 30, fps: 30)   // red rises all the way

        var settings = CompressionSettings()
        settings.outputVideoFormat = format
        settings.frameRate = 10
        settings.outputDirectoryURL = dir
        let result = try await VideoProcessingService().convert(sourceURL: source, settings: settings, progressHandler: { _ in })

        #expect(result.frameCoverage == FrameCoverage(expected: 10, produced: 10))
        let decoded = try format == .gif ? Self.decodeGIF(result.outputURL) : Self.decodeWebP(result.outputURL)
        let reds = decoded.centres.map { Int($0[0]) }
        #expect(reds.count == 10)
        #expect(zip(reds, reds.dropFirst()).allSatisfy { $0 < $1 }, "\(reds)")
    }

    @Test("Cancelling stops a video that is being converted and leaves nothing behind",
          arguments: OutputVideoFormat.allCases)
    @MainActor
    func cancellingStopsVideo(format: OutputVideoFormat) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.mp4")
        try await Self.writeVideo(to: source, frameCount: 600, fps: 30)
        let scratchBefore = try Set(FileManager.default.contentsOfDirectory(atPath: FileService.tempDirectory.path))

        var settings = CompressionSettings()
        settings.outputVideoFormat = format
        settings.frameRate = 30
        let service = CompressionBatchService(), chosen = settings
        let batch = Task { await service.startBatch(items: [MediaItem(url: source)], settings: chosen) }
        // Until some frames are in, so that it is stopped in the middle.
        while (service.tasks.first?.progress ?? 0) < 0.02, !(service.tasks.first?.status.isCompleted ?? false) {
            try await Task.sleep(for: .milliseconds(5))
        }
        service.cancel()
        await batch.value

        #expect(service.tasks.map(\.status) == [.cancelled])
        #expect(service.completedCount == 0 && service.failedCount == 0)
        #expect(service.overallProgress == 1 && !service.isProcessing)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["clip.mp4"])
        let left = try await Self.leftInScratch(since: scratchBefore, format: format)
        #expect(left.isEmpty, "\(left)")
    }

    @Test("Cancelling stops an animated image that is being converted and leaves nothing behind",
          arguments: OutputVideoFormat.allCases)
    @MainActor
    func cancellingStopsAnimatedImage(format: OutputVideoFormat) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.gif")
        try Self.writeGIF(to: source, delays: Array(repeating: 0.1, count: 400), loopCount: 0, width: 320, height: 240)
        let scratchBefore = try Set(FileManager.default.contentsOfDirectory(atPath: FileService.tempDirectory.path))

        var settings = CompressionSettings()
        settings.outputVideoFormat = format
        let service = CompressionBatchService(), chosen = settings
        let batch = Task { await service.startBatch(items: [MediaItem(url: source)], settings: chosen) }
        // Until some frames are in, so that it is stopped in the middle.
        while (service.tasks.first?.progress ?? 0) < 0.02, !(service.tasks.first?.status.isCompleted ?? false) {
            try await Task.sleep(for: .milliseconds(1))
        }
        service.cancel()
        await batch.value

        #expect(service.tasks.map(\.status) == [.cancelled])
        #expect(service.completedCount == 0 && service.failedCount == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["clip.gif"])
        let left = try await Self.leftInScratch(since: scratchBefore, format: format)
        #expect(left.isEmpty, "\(left)")
    }

    @Test("A video still converts to GIF when GIF is chosen")
    func videoToGIF() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("clip.mp4")
        try await Self.writeVideo(to: source, frameCount: 20, fps: 10)

        var settings = CompressionSettings()
        settings.outputVideoFormat = .gif
        settings.frameRate = 5
        settings.outputDirectoryURL = dir
        let result = try await VideoProcessingService().convert(sourceURL: source, settings: settings, progressHandler: { _ in })

        #expect(result.outputURL.lastPathComponent == "clip_jetiny.gif")
        let decoded = try Self.decodeGIF(result.outputURL)
        #expect(decoded.frameCount == 10)
        Self.expectClose(decoded.delays, Array(repeating: 0.2, count: 10))
    }

    @Test("Without the suffix, animations and videos take the source's name and are numbered when it is taken")
    func namesWithoutSuffix() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gif = dir.appendingPathComponent("clip.gif")
        try Self.writeGIF(to: gif, delays: [0.1, 0.2], loopCount: 0)
        let gifBytes = try Data(contentsOf: gif)
        let video = dir.appendingPathComponent("movie.mp4")
        try await Self.writeVideo(to: video, frameCount: 10, fps: 10)

        var settings = CompressionSettings()
        settings.outputVideoFormat = .gif
        settings.frameRate = 5
        settings.addsNameSuffix = false
        let fromGIF = try await AnimatedImageService().convert(sourceURL: gif, settings: settings, progressHandler: { _ in })
        let fromVideo = try await VideoProcessingService().convert(sourceURL: video, settings: settings, progressHandler: { _ in })

        #expect(fromGIF.outputURL.lastPathComponent == "clip_1.gif")
        #expect(try Data(contentsOf: gif) == gifBytes)
        #expect(fromVideo.outputURL.lastPathComponent == "movie.gif")
    }
}

// MARK: - Still formats

extension AnimationOutputTests {

    @Test("The still formats on offer are exactly those this Mac can write")
    func offeredStillFormats() {
        let writable = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        #expect(OutputImageFormat.available.contains(.webp))
        for format in OutputImageFormat.allCases {
            guard let identifier = format.imageIOTypeIdentifier else { continue }
            #expect(OutputImageFormat.available.contains(format) == writable.contains(identifier), "\(format)")
        }
    }

    @Test("AVIF and JPEG XL files are accepted exactly when this Mac can read them")
    func newerInputFormats() {
        let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        #expect(FileService.isMediaFile(URL(fileURLWithPath: "/tmp/photo.avif")) == readable.contains("public.avif"))
        #expect(FileService.isMediaFile(URL(fileURLWithPath: "/tmp/photo.jxl")) == readable.contains("public.jpeg-xl"))
    }

    @Test("HEIC and AVIF outputs decode back as that format at full size, transparency kept",
          arguments: [OutputImageFormat.heic, .avif])
    func lossyStillOutputs(format: OutputImageFormat) async throws {
        guard OutputImageFormat.available.contains(format) else { return }   // this system cannot write it
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Left half transparent, right half opaque red.
        let context = CGContext(
            data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 20, y: 0, width: 20, height: 30))
        let source = dir.appendingPathComponent("photo.png")
        let destination = try #require(CGImageDestinationCreateWithURL(source as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))

        var settings = CompressionSettings()
        settings.outputImageFormat = format
        settings.outputDirectoryURL = dir
        let result = try await ImageProcessingService().processImage(sourceURL: source, settings: settings, progressHandler: { _ in })

        #expect(result.outputURL.lastPathComponent == "photo_jetiny.\(format.fileExtension)")
        let output = try #require(CGImageSourceCreateWithURL(result.outputURL as CFURL, nil))
        #expect(CGImageSourceGetType(output) as String? == format.imageIOTypeIdentifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(output, 0, nil))
        #expect(image.width == 40 && image.height == 30)

        var pixels = [UInt8](repeating: 0, count: 40 * 30 * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let readback = CGContext(
                data: buffer.baseAddress, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 160,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            readback.draw(image, in: CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let leftAlpha = pixels[(15 * 40 + 5) * 4 + 3]
        let rightAlpha = pixels[(15 * 40 + 35) * 4 + 3]
        #expect(leftAlpha < 10)
        #expect(rightAlpha > 245)
    }
}

// MARK: - Limits

extension AnimationOutputTests {

    @Test("A large animation runs alone; a small one may share the machine")
    func animationCostFollowsFrameSize() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 3000 × 3000 = 9 MP per frame: the WebP encoder peaks near 45 MB per
        // megapixel, so two of these side by side would not fit an 8 GB machine.
        // An animated PNG rather than a GIF: ImageIO refuses to decode GIFs this
        // large at all, so a large GIF never gets as far as encoding.
        let large = dir.appendingPathComponent("large.png")
        guard let destination = CGImageDestinationCreateWithURL(
            large as CFURL, UTType.png.identifier as CFString, 2, nil
        ) else { throw FixtureError() }
        for index in 0..<2 {
            let frameProperties = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]]
            CGImageDestinationAddImage(
                destination,
                Self.solidImage(width: 3000, height: 3000, color: Self.colors[index]),
                frameProperties as CFDictionary
            )
        }
        #expect(CGImageDestinationFinalize(destination))
        let small = dir.appendingPathComponent("small.gif")
        try Self.writeGIF(to: small, delays: [0.1, 0.1], loopCount: 0)

        let processor = AnimationProcessor()
        let largeItem = MediaItem(url: large)
        #expect(largeItem.mediaType == .animation)
        #expect(largeItem.pixelWidth == 3000 && largeItem.pixelHeight == 3000)
        #expect(processor.cost(for: largeItem, settings: CompressionSettings()) == .exclusive)
        #expect(processor.cost(for: MediaItem(url: small), settings: CompressionSettings()) == .heavy)
    }

    @Test("Absurd frame delays and loop counts are clamped instead of overflowing")
    func timingIsClamped() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // An hour per frame used to overflow the 32-bit millisecond timestamp at
        // frame 598 and crash the app. Colours alternate so no frames get merged.
        let webpURL = dir.appendingPathComponent("slow.webp")
        let webp = try WebPAnimationSink(url: webpURL, quality: 50, loopCount: 1_000_000_000)
        for index in 0..<600 {
            try webp.add(Self.solidImage(width: 8, height: 8, color: Self.colors[index % 2]), delay: 3600)
        }
        try webp.finish()
        let decodedWebP = try Self.decodeWebP(webpURL)
        #expect(decodedWebP.frameCount == 600)
        #expect(decodedWebP.delays.allSatisfy { abs($0 - AnimationOutput.maxFrameDelay) < 0.011 })
        #expect(decodedWebP.loopCount == AnimationOutput.maxLoopCount)

        let gifURL = dir.appendingPathComponent("slow.gif")
        let gif = try GIFSink(url: gifURL, frameCapacity: 2, loopCount: -5)
        try gif.add(Self.solidImage(color: Self.colors[0]), delay: 3600)
        try gif.add(Self.solidImage(color: Self.colors[1]), delay: .infinity)
        try gif.finish()
        let decodedGIF = try Self.decodeGIF(gifURL)
        #expect(decodedGIF.frameCount == 2)
        #expect(decodedGIF.delays.allSatisfy { $0 <= AnimationOutput.maxFrameDelay + 0.011 })
        #expect(decodedGIF.loopCount == 0)
    }
}
