import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import libwebp

/// Where the frames of an animation go.
///
/// Videos and animated images read their frames in different ways but write them
/// the same way, so the two frame loops share these sinks instead of each having a
/// GIF and a WebP branch of their own.
protocol AnimationSink: AnyObject {
    /// True when every added frame stays in memory until `finish` — the frame
    /// loops watch process memory for these and stop early if it gets too high.
    var buffersAllFrames: Bool { get }

    /// `delay` is how long this frame stays on screen, in seconds.
    func add(_ frame: CGImage, delay: Double) throws

    /// Write the file. Throws if nothing was added.
    func finish() throws
}

enum AnimationOutput {
    /// Frame ceiling for any animation. A memory guard, not a quality setting, so
    /// the number itself is not to be tuned; reaching it is reported to the user
    /// as an incomplete conversion.
    static let maxFrames = 1000

    /// Process memory above which a buffering sink stops taking frames (1.5 GB).
    static let maxBufferedBytes: UInt64 = 1_500_000_000

    /// Longest a single frame may stay on screen, in seconds: the most a GIF can
    /// express (16-bit centiseconds). Source files can declare far more, and an
    /// unclamped hour per frame overflows libwebp's 32-bit millisecond timestamp
    /// within 600 frames. 1000 frames at this ceiling still fit comfortably.
    static let maxFrameDelay = 655.35

    /// Largest loop count either format can store (16 bits in GIF and WebP alike).
    static let maxLoopCount = 65_535

    /// A frame delay both formats can store: at least 10 ms, at most
    /// `maxFrameDelay`. A delay that is not a number at all gets the usual 0.1 s.
    static func clampedDelay(_ delay: Double) -> Double {
        guard delay.isFinite else { return 0.1 }
        return min(max(delay, 0.01), maxFrameDelay)
    }

    /// A loop count both formats can store; 0 means forever.
    static func clampedLoopCount(_ count: Int) -> Int {
        min(max(count, 0), maxLoopCount)
    }

    static func makeSink(
        format: OutputVideoFormat,
        url: URL,
        frameCapacity: Int,
        loopCount: Int,
        quality: Double
    ) throws -> AnimationSink {
        switch format {
        case .gif:
            return try GIFSink(url: url, frameCapacity: frameCapacity, loopCount: loopCount)
        case .animatedWebP:
            return try WebPAnimationSink(url: url, quality: Float(quality), loopCount: loopCount)
        }
    }
}

// MARK: - GIF

/// ImageIO's GIF writer. It holds every frame until `finish`.
final class GIFSink: AnimationSink {
    let buffersAllFrames = true
    private let url: URL
    private let destination: CGImageDestination
    private var frameCount = 0
    /// What rounding has kept from the frames so far, in hundredths of a second.
    private var owed = 0.0

    init(url: URL, frameCapacity: Int, loopCount: Int) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            max(frameCapacity, 1),
            nil
        ) else {
            throw ProcessingFailure.cannotCreateVideoOutput
        }
        let properties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFLoopCount as String: AnimationOutput.clampedLoopCount(loopCount)
            ]
        ]
        CGImageDestinationSetProperties(destination, properties as CFDictionary)
        self.url = url
        self.destination = destination
    }

    /// A GIF counts time in hundredths of a second. Rounding every frame by itself
    /// adds up: 30 frames a second would play 11% too fast. So what one frame loses
    /// goes to the next, and no frame is more than a hundredth off.
    private func storable(_ delay: Double) -> Double {
        let wanted = AnimationOutput.clampedDelay(delay) * 100
        // Browsers slow a frame of 1 down to 10, so only one that short may become it.
        let shortest = min(wanted.rounded(), 2)
        let longest = (AnimationOutput.maxFrameDelay * 100).rounded()
        let stored = min(max((wanted + owed).rounded(), shortest), longest)
        owed = min(max(wanted + owed - stored, -0.5), 0.5)
        return stored / 100
    }

    func add(_ frame: CGImage, delay: Double) throws {
        let delay = storable(delay)
        let properties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFDelayTime as String: delay,
                kCGImagePropertyGIFUnclampedDelayTime as String: delay
            ]
        ]
        CGImageDestinationAddImage(destination, frame, properties as CFDictionary)
        frameCount += 1
    }

    func finish() throws {
        guard frameCount > 0 else { throw ProcessingFailure.noFramesExtracted }
        // The system reports success even when the last few kilobytes did not fit on the
        // disk. A complete GIF ends with the end of a block and the end of the file.
        guard CGImageDestinationFinalize(destination), FileService.file(url, endsWith: Data([0x00, 0x3B])) else {
            throw ProcessingFailure.cannotWriteVideo
        }
    }
}

// MARK: - Animated WebP

/// libwebp's animation encoder (`WebPAnimEncoder`, from the mux library that
/// libwebp-Xcode already compiles in). The Swift-WebP wrapper only covers stills,
/// so this talks to the C API directly.
///
/// Frames are encoded as they arrive, so memory stays at about one frame plus
/// the encoded bytes however long the animation is — which is why this sink does
/// not need the memory guard that the GIF one does.
final class WebPAnimationSink: AnimationSink {
    let buffersAllFrames = false

    private let url: URL
    private let quality: Float
    private let loopCount: Int
    private var encoder: OpaquePointer?
    private var config = WebPConfig()
    /// Fixed by the first frame; later frames are drawn to fit it.
    private var frameWidth = 0
    private var frameHeight = 0
    private var timestampMs = 0

    init(url: URL, quality: Float, loopCount: Int) throws {
        self.url = url
        self.quality = quality
        self.loopCount = AnimationOutput.clampedLoopCount(loopCount)
        guard WebPConfigPreset(&config, WEBP_PRESET_DEFAULT, quality) != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: "WebPConfigPreset")
        }
        config.thread_level = 1
        guard WebPValidateConfig(&config) != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: "WebPValidateConfig")
        }
    }

    deinit {
        if let encoder { WebPAnimEncoderDelete(encoder) }
    }

    func add(_ frame: CGImage, delay: Double) throws {
        if encoder == nil { try start(width: frame.width, height: frame.height) }
        guard let encoder else { return }

        var pixels = try Self.straightRGBA(frame, width: frameWidth, height: frameHeight)

        var picture = WebPPicture()
        guard WebPPictureInit(&picture) != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: "WebPPictureInit")
        }
        defer { WebPPictureFree(&picture) }
        picture.use_argb = 1
        picture.width = Int32(frameWidth)
        picture.height = Int32(frameHeight)

        let imported = pixels.withUnsafeMutableBufferPointer { buffer in
            WebPPictureImportRGBA(&picture, buffer.baseAddress, Int32(frameWidth * 4))
        }
        guard imported != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: "WebPPictureImportRGBA")
        }

        // `Int32(exactly:)` rather than `Int32(_:)`: an out-of-range timestamp has to
        // fail this file, not crash the app. The clamped delays below keep 1000
        // frames far inside the range, so this is a backstop, not the limit.
        guard let start = Int32(exactly: timestampMs) else {
            throw ProcessingFailure.webpEncodingFailed(detail: "timestamp out of range")
        }
        guard WebPAnimEncoderAdd(encoder, &picture, start, &config) != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: Self.lastError(of: encoder))
        }
        // A frame is never shorter than 10 ms; zero-length frames would collapse.
        timestampMs += Int((AnimationOutput.clampedDelay(delay) * 1000).rounded())
    }

    func finish() throws {
        guard let encoder else { throw ProcessingFailure.noFramesExtracted }

        // A NULL frame marks the end; its timestamp closes the last frame's duration.
        guard let end = Int32(exactly: timestampMs) else {
            throw ProcessingFailure.webpEncodingFailed(detail: "timestamp out of range")
        }
        guard WebPAnimEncoderAdd(encoder, nil, end, nil) != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: Self.lastError(of: encoder))
        }

        var data = WebPData()
        WebPDataInit(&data)
        defer { WebPDataClear(&data) }
        guard WebPAnimEncoderAssemble(encoder, &data) != 0, let bytes = data.bytes else {
            throw ProcessingFailure.webpEncodingFailed(detail: Self.lastError(of: encoder))
        }
        do {
            try Data(bytes: bytes, count: data.size).write(to: url)
        } catch {
            throw ProcessingFailure.cannotWriteVideo
        }
    }

    private func start(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw ProcessingFailure.cannotDecodeImage }
        var options = WebPAnimEncoderOptions()
        guard WebPAnimEncoderOptionsInit(&options) != 0 else {
            throw ProcessingFailure.webpEncodingFailed(detail: "WebPAnimEncoderOptionsInit")
        }
        options.anim_params.loop_count = Int32(loopCount)
        guard let created = WebPAnimEncoderNew(Int32(width), Int32(height), &options) else {
            throw ProcessingFailure.webpEncodingFailed(detail: "WebPAnimEncoderNew")
        }
        encoder = created
        frameWidth = width
        frameHeight = height
    }

    private static func lastError(of encoder: OpaquePointer) -> String {
        guard let message = WebPAnimEncoderGetError(encoder) else { return "WebPAnimEncoder" }
        return String(cString: message)
    }

    /// The frame as 8-bit sRGB RGBA with **straight** (non-premultiplied) alpha,
    /// which is what `WebPPictureImportRGBA` expects. A bitmap context can only
    /// produce premultiplied pixels, so partially transparent ones are divided back
    /// out; feeding premultiplied values in would darken every soft edge.
    static func straightRGBA(_ image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw ProcessingFailure.cannotDecodeImage }

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[i + 3])
            guard alpha > 0, alpha < 255 else { continue }
            for c in 0..<3 {
                pixels[i + c] = UInt8(min(255, (Int(pixels[i + c]) * 255 + alpha / 2) / alpha))
            }
        }
        return pixels
    }
}
