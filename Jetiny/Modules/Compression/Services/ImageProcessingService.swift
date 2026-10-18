import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import AppKit
import WebP

actor ImageProcessingService {

    func processImage(
        sourceURL: URL,
        settings: CompressionSettings,
        progressHandler: @Sendable (Double) -> Void
    ) async throws -> ProcessingResult {
        progressHandler(0.1)

        // 1. Load image with orientation applied
        let cgImage = try loadImage(from: sourceURL)
        progressHandler(0.3)

        // 2. Resize first if needed (before compression — saves memory)
        // Guard: maxWidth <= 0 is treated as "no limit"
        let resized: CGImage
        if let maxWidth = settings.maxWidth, maxWidth > 0, cgImage.width > maxWidth {
            resized = resizeImage(cgImage, maxWidth: maxWidth)
        } else {
            resized = cgImage
        }
        progressHandler(0.4)

        // 2.5 Apply watermark if enabled
        let watermarked: CGImage
        if settings.watermark.mode != .none {
            watermarked = WatermarkService.applyWatermark(to: resized, settings: settings.watermark)
        } else {
            watermarked = resized
        }
        progressHandler(0.5)

        // 3. Prepare metadata (not applicable for WebP — WebP strips metadata)
        let metadata: [String: Any]?
        if settings.stripEXIF || settings.outputImageFormat == .webp {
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

        let outputURL = OutputPath.forSource(
            sourceURL,
            format: settings.outputImageFormat.fileExtension,
            outputDirectory: settings.outputDirectoryURL
        )

        // 5. Encode to target format (atomic write via temp file)
        let tempURL = FileService.tempDirectory.appendingPathComponent(UUID().uuidString + "." + settings.outputImageFormat.fileExtension)

        switch settings.outputImageFormat {
        case .png:
            try encodeToPNG(watermarked, metadata: metadata, outputURL: tempURL)
        case .jpeg, .heic, .avif:
            guard let typeIdentifier = settings.outputImageFormat.imageIOTypeIdentifier else {
                throw ProcessingFailure.unsupportedOutputFormat
            }
            try encodeLossy(
                watermarked,
                typeIdentifier: typeIdentifier,
                quality: settings.qualityNormalized,
                metadata: metadata,
                outputURL: tempURL
            )
        case .webp:
            try encodeToWebP(watermarked, quality: Float(settings.quality), outputURL: tempURL)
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

        if isRAW {
            // Force full-resolution RAW demosaicing (not embedded preview)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
            let maxDim = max(width, height)
            if maxDim > 0 {
                options[kCGImageSourceThumbnailMaxPixelSize] = maxDim
            }
            options[kCGImageSourceShouldAllowFloat] = true
        }

        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return cgImage
        }

        // Fallback: direct image creation (no orientation fix)
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceShouldAllowFloat: true
        ] as CFDictionary) else {
            throw ProcessingFailure.cannotDecodeImage
        }
        return image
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
            bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        } else {
            bpc = image.bitsPerComponent
            colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
            bitmapInfo = image.bitmapInfo.rawValue
        }

        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: bpc,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))

        return context.makeImage() ?? image
    }

    // MARK: - Encoding

    private func encodeToPNG(_ image: CGImage, metadata: [String: Any]?, outputURL: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.png.identifier as CFString,
            1, nil
        ) else {
            throw ProcessingFailure.cannotCreateImageOutput
        }

        CGImageDestinationAddImage(destination, image, metadata as CFDictionary?)

        guard CGImageDestinationFinalize(destination) else {
            throw ProcessingFailure.cannotWriteImage
        }
    }

    private func encodeToWebP(_ image: CGImage, quality: Float, outputURL: URL) throws {
        let encoder = WebPEncoder()

        // Detect pixel format to skip expensive RGBA conversion when possible
        if let (directImage, format) = detectWebPPixelFormat(image) {
            var config = WebPEncoderConfig.preset(.photo, quality: quality)
            config.method = 2       // 0=fast, 6=slow; 2 is ~2-3x faster than default 4
            config.threadLevel = 1  // enable multi-threaded encoding
            do {
                let data = try encoder.encode(directImage, format: format, config: config)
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
            let data = try encoder.encode(rgbaImage, config: config)
            try data.write(to: outputURL, options: .atomic)
        } catch {
            throw ProcessingFailure.webpEncodingFailed(detail: error.localizedDescription)
        }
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

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            typeIdentifier as CFString,
            1, nil
        ) else {
            throw ProcessingFailure.cannotCreateImageOutput
        }

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            throw ProcessingFailure.cannotWriteImage
        }
    }
}
