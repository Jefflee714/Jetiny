import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import AppKit
import WebP

actor ImageProcessingService {

    /// - Parameter drawings: the picture at its final sizes, for a source this service
    ///   cannot open itself (see `ImageProcessor.drawings`). One for every icon size
    ///   when writing an ICO, otherwise a single one.
    func processImage(
        sourceURL: URL,
        drawings: [CGImage]? = nil,
        settings: CompressionSettings,
        progressHandler: @Sendable (Double) -> Void
    ) async throws -> ProcessingResult {
        progressHandler(0.1)

        // 1. Load image with orientation applied
        let cgImage: CGImage
        if let drawings {
            guard let first = drawings.first else { throw ProcessingFailure.cannotDecodeImage }
            cgImage = first
        } else {
            cgImage = try loadImage(from: sourceURL)
        }
        progressHandler(0.3)

        // 2. Resize first if needed (before compression — saves memory)
        // Guard: maxWidth <= 0 is treated as "no limit"
        // An ICO holds the picture at several sizes; every other format holds one.
        let resized: [CGImage]
        if settings.outputImageFormat == .ico {
            resized = try drawings ?? iconImages(from: cgImage, sizes: settings.iconSizes)
        } else if let maxWidth = settings.maxWidth, maxWidth > 0, cgImage.width > maxWidth {
            resized = [resizeImage(cgImage, maxWidth: maxWidth)]
        } else {
            resized = [cgImage]
        }
        progressHandler(0.4)

        // 2.5 Apply watermark if enabled
        let watermarked: [CGImage]
        if settings.watermark.mode != .none {
            watermarked = try resized.map { try WatermarkService.applyWatermark(to: $0, settings: settings.watermark) }
        } else {
            watermarked = resized
        }
        progressHandler(0.5)

        // 3. Prepare metadata (not applicable for WebP and ICO, which are written without any)
        let metadata: [String: Any]?
        if settings.stripEXIF || settings.outputImageFormat == .webp || settings.outputImageFormat == .ico {
            metadata = nil
        } else {
            if let sourceMeta = MetadataService.readMetadata(from: sourceURL) {
                var cleaned = sourceMeta
                // Remove orientation from all levels — pixels are already rotated by loadImage
                cleaned.removeValue(forKey: kCGImagePropertyOrientation as String)
                if var tiff = cleaned[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
                    tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation as String)
                    cleaned[kCGImagePropertyTIFFDictionary as String] = tiff
                }
                metadata = cleaned
            } else {
                metadata = nil
            }
        }
        progressHandler(0.6)

        // 4. Determine output path
        let outputDir = settings.outputDirectoryURL ?? sourceURL.deletingLastPathComponent()
        guard FileService.isWritable(outputDir) else {
            throw ProcessingFailure.outputDirectoryNotWritable
        }

        let reservation = try OutputPath.reserve(
            for: sourceURL,
            format: settings.outputImageFormat.fileExtension,
            outputDirectory: settings.outputDirectoryURL,
            addsSuffix: settings.addsNameSuffix
        )
        defer { reservation.release() }
        let outputURL = reservation.url

        // 5. Encode to target format (atomic write via temp file)
        let tempURL = FileService.tempDirectory.appendingPathComponent(UUID().uuidString + "." + settings.outputImageFormat.fileExtension)

        switch settings.outputImageFormat {
        case .png:
            try encodeToPNG(watermarked[0], metadata: metadata, outputURL: tempURL)
        case .jpeg, .heic, .avif:
            guard let typeIdentifier = settings.outputImageFormat.imageIOTypeIdentifier else {
                throw ProcessingFailure.unsupportedOutputFormat
            }
            try encodeLossy(
                settings.outputImageFormat == .jpeg
                    ? onWhite(watermarked[0])
                    : withEncodableTransparency(watermarked[0], for: settings.outputImageFormat),
                typeIdentifier: typeIdentifier,
                // macOS cannot write an AVIF at exactly 100% and gives no reason.
                quality: settings.outputImageFormat == .avif
                    ? min(settings.qualityNormalized, 0.99)
                    : settings.qualityNormalized,
                metadata: metadata,
                outputURL: tempURL
            )
        case .webp:
            try encodeToWebP(watermarked[0], quality: Float(settings.quality), outputURL: tempURL)
        case .ico:
            try encodeToICO(watermarked, outputURL: tempURL)
        }
        progressHandler(0.9)

        // 6. Atomic move from temp to final location
        try FileManager.default.moveItem(at: tempURL, to: outputURL)

        // 7. Preserve original file's modification date
        if let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            try? FileManager.default.setAttributes(
                [.modificationDate: modDate],
                ofItemAtPath: outputURL.path
            )
        }
        progressHandler(1.0)

        // 8. Build result
        let outputSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int64) ?? 0

        return ProcessingResult(
            outputURL: outputURL,
            originalSize: (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? 0,
            compressedSize: outputSize
        )
    }

    /// How large the file a batch would write for this image with these settings is.
    ///
    /// Converts the whole image for real and throws the result away. Anything
    /// cheaper — a scaled-down copy, a guess from the quality setting — is off by
    /// enough to mislead someone choosing a quality.
    ///
    /// Calls on one service run one at a time, and a call cancelled while waiting
    /// for its turn does no work, so a slider being dragged does not pile up
    /// full-size conversions.
    func measureOutputSize(
        sourceURL: URL,
        drawings: [CGImage]? = nil,
        settings: CompressionSettings
    ) async throws -> Int64 {
        try Task.checkCancellation()
        var scratch = settings
        scratch.outputDirectoryURL = FileService.tempDirectory
        let result = try await processImage(
            sourceURL: sourceURL, drawings: drawings, settings: scratch, progressHandler: { _ in }
        )
        // A leftover only takes up space until the next launch clears the folder.
        try? FileManager.default.removeItem(at: result.outputURL)
        return result.compressedSize
    }

    // MARK: - Image Loading

    private func loadImage(from url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ProcessingFailure.cannotReadImage
        }

        // Check if this is a RAW image
        let isRAW: Bool = {
            guard let sourceType = CGImageSourceGetType(source) as String? else { return false }
            return UTType(sourceType)?.conforms(to: .rawImage) ?? false
        }()

        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false
        ]

        // Always ask for the full size: without a limit of our own, the system applies
        // one of 10,000 pixels, and a RAW file would give its embedded preview.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maxDim = max(width, height)
        if maxDim > 0 {
            options[kCGImageSourceThumbnailMaxPixelSize] = maxDim
        }
        if isRAW {
            options[kCGImageSourceShouldAllowFloat] = true
        }

        // A damaged HEIC or AVIF gives an image all the same, only one without pixels,
        // and whatever is made from it comes out blank.
        let type = CGImageSourceGetType(source) as String? ?? ""
        func withPixels(_ image: CGImage) throws -> CGImage {
            if Self.typesOpenedWhenDamaged.contains(type), !Self.hasPixels(image) {
                throw ProcessingFailure.cannotDecodeImage
            }
            return image
        }

        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return try withPixels(cgImage)
        }

        // Fallback: direct image creation (no orientation fix)
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceShouldAllowFloat: true
        ] as CFDictionary) else {
            throw ProcessingFailure.cannotDecodeImage
        }
        return try withPixels(image)
    }

    private static let typesOpenedWhenDamaged: Set = [
        "public.heic", "public.heics", "public.heif", "public.avif", "public.avis",
    ]

    /// Asking an image for its pixels settles it, but doubles the memory a photo takes.
    /// So the one in the middle is drawn first, and only if nothing shows there, as in
    /// a picture that is transparent in the middle, are all of them asked for.
    private static func hasPixels(_ image: CGImage) -> Bool {
        var middle: [UInt8] = [0, 0, 0, 0]
        middle.withUnsafeMutableBytes { pixel in
            CGContext(
                data: pixel.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        }
        return middle[3] > 0 || image.dataProvider?.data != nil
    }

    // MARK: - Resize

    private func resizeImage(_ image: CGImage, maxWidth: Int) -> CGImage {
        let originalWidth = image.width
        let originalHeight = image.height

        guard originalWidth > maxWidth else { return image }

        let scale = CGFloat(maxWidth) / CGFloat(originalWidth)
        let newWidth = maxWidth
        let newHeight = Int(CGFloat(originalHeight) * scale)

        guard newWidth > 0, newHeight > 0 else { return image }

        // For high bit-depth images (RAW 16-bit), convert to 8-bit sRGB
        // to reduce memory and ensure encoder compatibility
        let bpc: Int
        let colorSpace: CGColorSpace
        let bitmapInfo: UInt32

        if image.bitsPerComponent > 8 {
            bpc = 8
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
            bitmapInfo = switch image.alphaInfo {
            case .none, .noneSkipLast, .noneSkipFirst: CGImageAlphaInfo.noneSkipLast.rawValue
            default: CGImageAlphaInfo.premultipliedLast.rawValue
            }
        } else {
            bpc = image.bitsPerComponent
            colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
            // A bitmap can only be drawn into with colours multiplied by their
            // transparency. Transparent HEIC and AVIF files arrive without.
            let layout = image.bitmapInfo.rawValue & ~CGBitmapInfo.alphaInfoMask.rawValue
            bitmapInfo = switch image.alphaInfo {
            case .last: layout | CGImageAlphaInfo.premultipliedLast.rawValue
            case .first: layout | CGImageAlphaInfo.premultipliedFirst.rawValue
            default: image.bitmapInfo.rawValue
            }
        }

        // Any layout the system still refuses is drawn in plain sRGB: handing the
        // image back as it is would ignore the chosen width without saying so.
        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: bpc,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) ?? CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))

        return context.makeImage() ?? image
    }

    private func iconImages(from image: CGImage, sizes: Set<Int>) throws -> [CGImage] {
        let usable = IconEncoder.usableSizes(sizes, width: image.width, height: image.height)
        guard !usable.isEmpty else { throw ProcessingFailure.noIconSizeFits }
        return try usable.map { side in
            guard let fitted = IconEncoder.fit(image, side: side) else {
                throw ProcessingFailure.cannotDecodeImage
            }
            return fitted
        }
    }

    // MARK: - Encoding

    private func encodeToICO(_ images: [CGImage], outputURL: URL) throws {
        guard let typeIdentifier = OutputImageFormat.ico.imageIOTypeIdentifier else {
            throw ProcessingFailure.unsupportedOutputFormat
        }
        let frames = try images.map { image in
            // Each one fills its size on the longer side, so that side is the size.
            guard let frame = IconEncoder.square(image, side: max(image.width, image.height)) else {
                throw ProcessingFailure.cannotCreateImageOutput
            }
            return frame
        }
        try IconEncoder.write(frames, typeIdentifier: typeIdentifier, to: outputURL)
    }

    private func encodeToPNG(_ image: CGImage, metadata: [String: Any]?, outputURL: URL) throws {
        try Self.writePNG(image, properties: metadata as CFDictionary?, to: outputURL)
    }

    /// PNG files are large, so the system writes this one straight to the disk. It does
    /// not notice when only the last few kilobytes did not fit; the end of the file does.
    static func writePNG(_ image: CGImage, properties: CFDictionary?, to outputURL: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.png.identifier as CFString,
            1, nil
        ) else {
            throw ProcessingFailure.cannotCreateImageOutput
        }

        CGImageDestinationAddImage(destination, image, properties)

        guard CGImageDestinationFinalize(destination),
              FileService.file(outputURL, endsWith: Data("IEND".utf8) + [0xAE, 0x42, 0x60, 0x82]) else {
            FileService.removeUnfinished(outputURL)
            throw ProcessingFailure.cannotWriteImage
        }
    }

    /// Has the system encode in memory, and does the writing itself.
    ///
    /// Given a file to write to, the system's encoders report success even when the
    /// disk was full: HEIC and AVIF leave an empty file behind, and all of them one
    /// that lacks its last few kilobytes when only those did not fit.
    static func write(
        _ image: CGImage, as typeIdentifier: String, properties: CFDictionary?, to outputURL: URL
    ) throws {
        let file = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            file, typeIdentifier as CFString, 1, nil
        ) else {
            throw ProcessingFailure.cannotCreateImageOutput
        }

        CGImageDestinationAddImage(destination, image, properties)

        guard CGImageDestinationFinalize(destination) else {
            throw ProcessingFailure.cannotWriteImage
        }
        do {
            try file.write(to: outputURL, options: .atomic)
        } catch {
            throw ProcessingFailure.cannotWriteImage
        }
    }

    /// The longest side a WebP file can have (14 bits, 0 not counted).
    private static let maxWebPSide = 16_383

    private func encodeToWebP(_ image: CGImage, quality: Float, outputURL: URL) throws {
        guard max(image.width, image.height) <= Self.maxWebPSide else { throw ProcessingFailure.tooLargeForWebP }
        let encoder = WebPEncoder()
        let image = try withStraightAlpha(image)

        // Detect pixel format to skip expensive RGBA conversion when possible
        if let (directImage, format) = detectWebPPixelFormat(image) {
            var config = WebPEncoderConfig.preset(.photo, quality: quality)
            config.method = 2       // 0=fast, 6=slow; 2 is ~2-3x faster than default 4
            config.threadLevel = 1  // enable multi-threaded encoding
            do {
                let data = try encode(directImage, format: format, config: config, with: encoder)
                try data.write(to: outputURL, options: .atomic)
                return
            } catch {
                // Fall through to ensureRGBA path
            }
        }

        // Fallback: convert to guaranteed RGBA format
        let rgbaImage = try ensureRGBA(image)
        var config = WebPEncoderConfig.preset(.photo, quality: quality)
        config.method = 2
        config.threadLevel = 1
        do {
            let data = try encode(rgbaImage, format: .rgba, config: config, with: encoder)
            try data.write(to: outputURL, options: .atomic)
        } catch {
            throw ProcessingFailure.webpEncodingFailed(detail: error.localizedDescription)
        }
    }

    /// Hands libwebp the image's own pixels, and holds on to them until it is done.
    ///
    /// The package can take a `CGImage` directly, but it lets go of the pixels before
    /// libwebp reads them. For an image whose pixels are decoded on demand, such as a
    /// transparent HEIC, that memory is often in use for something else by then, and
    /// the file comes out as noise without any error.
    private func encode(
        _ image: CGImage, format: WebPEncodePixelFormat, config: WebPEncoderConfig, with encoder: WebPEncoder
    ) throws -> Data {
        guard let pixels = image.dataProvider?.data,
              CFDataGetLength(pixels) >= image.bytesPerRow * (image.height - 1) + image.width * 4 else {
            throw ProcessingFailure.cannotDecodeImage
        }
        return try withExtendedLifetime(pixels) {
            try encoder.encode(
                UnsafeBufferPointer(start: CFDataGetBytePtr(pixels), count: CFDataGetLength(pixels)),
                format: format, config: config,
                originWidth: image.width, originHeight: image.height, stride: image.bytesPerRow
            )
        }
    }

    /// libwebp expects colours that have not been multiplied by their transparency,
    /// while images decoded or drawn by the system nearly always are. Handed over as
    /// they are, every half-transparent pixel comes out darker, which shows as a dark
    /// line around a cut-out logo.
    ///
    /// It also takes every colour for sRGB, 8 bits each. A transparent HEIC in Display
    /// P3 or with 10 bits is not multiplied, but would come out paler or, converted
    /// further down, darker. So it goes the same way.
    private func withStraightAlpha(_ image: CGImage) throws -> CGImage {
        let isMultiplied = image.alphaInfo == .premultipliedLast || image.alphaInfo == .premultipliedFirst
        let isStraight = image.alphaInfo == .last || image.alphaInfo == .first
        guard isMultiplied
                || (isStraight && (image.colorSpace?.name != CGColorSpace.sRGB || image.bitsPerComponent != 8))
        else { return image }
        let pixels = try WebPAnimationSink.straightRGBA(image, width: image.width, height: image.height)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let straight = CGImage(
                  width: image.width, height: image.height,
                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { throw ProcessingFailure.cannotDecodeImage }
        return straight
    }

    /// Detect if a CGImage can be passed directly to WebP encoder
    /// without an expensive RGBA conversion.
    /// Returns the image and its pixel format, or nil if conversion is needed.
    private func detectWebPPixelFormat(_ image: CGImage) -> (CGImage, WebPEncodePixelFormat)? {
        // Must be 8 bits per component
        guard image.bitsPerComponent == 8 else { return nil }
        // Must be 4 bytes per pixel (32-bit)
        guard image.bitsPerPixel == 32 else { return nil }

        let alphaInfo = CGImageAlphaInfo(
            rawValue: image.bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue
        )
        let byteOrder = CGBitmapInfo(
            rawValue: image.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue
        )

        // RGBA byte order: big-endian or default with last/noneSkipLast alpha
        if alphaInfo == .premultipliedLast || alphaInfo == .last || alphaInfo == .noneSkipLast {
            if byteOrder == [] || byteOrder == .byteOrder32Big {
                return (image, .rgba)
            }
        }

        // BGRA byte order: little-endian with first/noneSkipFirst alpha
        // This is very common on macOS (Apple's preferred internal format)
        if alphaInfo == .premultipliedFirst || alphaInfo == .first || alphaInfo == .noneSkipFirst {
            if byteOrder == .byteOrder32Little {
                return (image, .bgra)
            }
        }

        return nil
    }

    /// Convert CGImage to standard 8-bit RGBA format (required by WebP encoder)
    private func ensureRGBA(_ image: CGImage) throws -> CGImage {
        let width = image.width
        let height = image.height

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ProcessingFailure.cannotDecodeImage
        }

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw ProcessingFailure.cannotDecodeImage
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let result = context.makeImage() else {
            throw ProcessingFailure.cannotDecodeImage
        }
        return result
    }

    /// JPEG has no transparency. The system fills it with white, but only for colours
    /// that are multiplied by their transparency; behind any other it puts black.
    /// Only those are redrawn: every photo from an iPhone claims to have
    /// transparency too, and drawing it again would cost memory for nothing.
    private func onWhite(_ image: CGImage) throws -> CGImage {
        guard image.alphaInfo == .last || image.alphaInfo == .first else { return image }
        func bitmap(_ space: CGColorSpace?) -> CGContext? {
            space.flatMap {
                CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: $0, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
            }
        }
        guard let context = bitmap(image.colorSpace) ?? bitmap(CGColorSpace(name: CGColorSpace.sRGB)) else {
            throw ProcessingFailure.cannotCreateImageOutput
        }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.draw(image, in: frame)
        guard let flat = context.makeImage() else { throw ProcessingFailure.cannotCreateImageOutput }
        return flat
    }

    /// Two kinds of transparent images come out entirely blank, with the encoder
    /// reporting success:
    ///
    /// - Greyscale ones, in HEIC and AVIF. In full colour they come out right.
    /// - Large ones in AVIF, when they have more than 8 bits per colour and are not
    ///   multiplied by their transparency, which is how a 10-bit HEIC or AVIF is read.
    ///   Multiplied they come out right, and keep their depth and colour space.
    private func withEncodableTransparency(_ image: CGImage, for format: OutputImageFormat) throws -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipLast, .noneSkipFirst: return image
        case _ where image.colorSpace?.model == .monochrome: return try ensureRGBA(image)
        case .last, .first:
            guard format == .avif, image.bitsPerComponent > 8 else { return image }
            guard let space = image.colorSpace, let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 16, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            ) else { return try ensureRGBA(image) }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let multiplied = context.makeImage() else { throw ProcessingFailure.cannotCreateImageOutput }
            return multiplied
        default: return image
        }
    }

    /// JPEG, HEIC and AVIF: all three are lossy ImageIO encodes that take the same
    /// quality key and carry metadata the same way (GPS and EXIF verified to survive
    /// for HEIC and AVIF, transparency too).
    private func encodeLossy(
        _ image: CGImage,
        typeIdentifier: String,
        quality: CGFloat,
        metadata: [String: Any]?,
        outputURL: URL
    ) throws {
        var properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]

        if let metadata {
            for (key, value) in metadata {
                properties[key as CFString] = value
            }
        }

        try Self.write(image, as: typeIdentifier, properties: properties as CFDictionary, to: outputURL)
    }
}
