import Testing
import AppKit
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Jetiny

/// Still images written to a real folder: which name they get, that several at
/// once never fight over one, and that several at once actually happens.
///
/// Everything goes through `ImageProcessor` rather than the service underneath,
/// because how the processor hands out the service is part of what is tested.
struct ImageOutputTests {

    // MARK: - Fixtures

    private struct FixtureError: Error {}

    private static func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jetiny-image-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A picture with enough detail that encoding it takes a while — a flat colour
    /// finishes so quickly that two conversions would hardly ever overlap.
    private static func writePicture(to url: URL, width: Int, height: Int, type: UTType) throws {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var noise: UInt32 = 7
        for i in stride(from: 0, to: pixels.count, by: 4) {
            noise = noise &* 1_664_525 &+ 1_013_904_223
            let x = (i / 4) % width, y = (i / 4) / width
            pixels[i] = UInt8((x / 16 + Int(noise >> 28)) & 255)
            pixels[i + 1] = UInt8((y / 12 + Int(noise >> 27 & 15)) & 255)
            pixels[i + 2] = UInt8((x + y) / 28 & 255)
        }
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let image = context.makeImage(),
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ) else { throw FixtureError() }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError() }
    }

    /// A red square in the middle of a transparent picture, half as wide and high as it.
    private static func cutOut(
        width: Int, height: Int, bits: Int = 8, space: CFString = CGColorSpace.sRGB
    ) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0,
            space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw FixtureError() }
        context.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let image = context.makeImage() else { throw FixtureError() }
        return image
    }

    /// Nothing that compresses well, so that the file has some size.
    private static func noise(width: Int, height: Int) throws -> CGImage {
        var generator = SystemRandomNumberGenerator()
        let bytes = Data((0..<width * height).flatMap { _ in
            withUnsafeBytes(of: generator.next() as UInt32) { Array($0.prefix(3)) + [255] }
        })
        guard let provider = CGDataProvider(data: bytes as CFData), let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ) else { throw FixtureError() }
        return image
    }

    private static func write(_ image: CGImage, to url: URL, type: UTType) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ) else { throw FixtureError() }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError() }
    }

    /// A picture read back from disk, in sRGB with straight transparency.
    private struct Pixels {
        let width: Int, height: Int
        let bytes: [UInt8]

        subscript(x: Int, y: Int) -> [Int] {
            bytes[(y * width + x) * 4..<(y * width + x + 1) * 4].map(Int.init)
        }

        func isClose(to expected: [Int], at point: (x: Int, y: Int)) -> Bool {
            zip(self[point.x, point.y], expected).allSatisfy { abs($0 - $1) <= 8 }
        }
    }

    private static func pixels(of url: URL) throws -> Pixels {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw FixtureError() }
        return Pixels(
            width: image.width, height: image.height,
            bytes: try WebPAnimationSink.straightRGBA(image, width: image.width, height: image.height)
        )
    }

    private static func fileNames(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    }

    // MARK: - Names

    @Test("Without the suffix, a PNG converted to PNG lands beside the original, which is untouched")
    func sameFormatWithoutSuffix() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("x.png")
        try Self.writePicture(to: source, width: 64, height: 48, type: .png)
        let sourceBytes = try Data(contentsOf: source)

        var settings = CompressionSettings()
        settings.outputImageFormat = .png
        settings.addsNameSuffix = false
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })

        #expect(result.outputURL.lastPathComponent == "x_1.png")
        #expect(try Self.fileNames(in: dir) == ["x.png", "x_1.png"])
        #expect(try Data(contentsOf: source) == sourceBytes)
    }

    // MARK: - A disk that is full

    /// A disk of a few megabytes, set up for one test.
    private struct SmallDisk {
        let folder: URL
        private let image: URL

        init(in dir: URL) throws {
            image = dir.appendingPathComponent("small.dmg")
            folder = dir.appendingPathComponent("small")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // HFS+ says how much is free to the byte, and APFS only after a while.
            try Self.run("create", "-size", "6m", "-fs", "HFS+", "-volname", "JetinyTest", image.path)
            try Self.run("attach", image.path, "-nobrowse", "-mountpoint", folder.path)
        }

        func remove() { try? Self.run("detach", folder.path, "-force") }

        func fill(leaving bytes: Int) throws {
            let filler = folder.appendingPathComponent("filler")
            try? FileManager.default.removeItem(at: filler)
            var disk = statfs()
            guard statfs(folder.path, &disk) == 0 else { throw FixtureError() }
            try Data(count: max(Int(disk.f_bavail) * Int(disk.f_bsize) - bytes, 0)).write(to: filler)
        }

        private static func run(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = arguments + ["-quiet"]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw FixtureError() }
        }
    }

    @Test("A file that does not fit on the disk is a failure, however little is missing")
    func fullDisk() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk = try SmallDisk(in: dir)
        defer { disk.remove() }
        let picture = try Self.noise(width: 640, height: 480)

        var writers: [(name: String, write: (URL) throws -> Void)] = OutputImageFormat.available
            .filter { ![.webp, .ico, .png].contains($0) }
            .compactMap { format in
                guard let type = format.imageIOTypeIdentifier else { return nil }
                return (format.rawValue, { try ImageProcessingService.write(picture, as: type, properties: nil, to: $0) })
            }
        writers.append(("PNG", { try ImageProcessingService.writePNG(picture, properties: nil, to: $0) }))
        writers.append(("GIF", { url in
            let sink = try GIFSink(url: url, frameCapacity: 1, loopCount: 0)
            try sink.add(picture, delay: 0.1)
            try sink.finish()
        }))
        #expect(writers.count >= 3)

        for (name, write) in writers {
            let whole = dir.appendingPathComponent("whole"), url = disk.folder.appendingPathComponent("picture")
            try write(whole)
            let size = try Data(contentsOf: whole).count

            // Room for all but the last block, for half, and for hardly anything.
            for room in [(size - 1) / 4096 * 4096, size / 2, 8192] {
                try? FileManager.default.removeItem(at: url)
                try disk.fill(leaving: room)
                #expect(throws: (any Error).self, "\(name), \(size) bytes with room for \(room)") { try write(url) }
            }
            try? FileManager.default.removeItem(at: url)
            try disk.fill(leaving: size * 3)
            try write(url)
            #expect(try Data(contentsOf: url).count == size, "\(name) with room to spare")
            try? FileManager.default.removeItem(at: whole)
        }
    }

    // MARK: - Transparency

    @Test("Half-transparent pixels keep their colour in WebP")
    func webpKeepsHalfTransparentColour() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("glass.png")
        let context = try #require(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 0.5)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let destination = try #require(CGImageDestinationCreateWithURL(
            source as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))

        var settings = CompressionSettings()
        settings.outputImageFormat = .webp
        settings.quality = 95
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })

        let written = try #require(CGImageSourceCreateWithURL(result.outputURL as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(written, 0, nil))
        let pixels = try WebPAnimationSink.straightRGBA(image, width: 64, height: 64)
        let middle = pixels[(32 * 64 + 32) * 4..<(32 * 64 + 33) * 4].map(Int.init)
        #expect(zip(middle, [230, 26, 26, 128]).allSatisfy { abs($0 - $1) <= 8 }, "\(middle)")
    }

    @Test("A transparent HEIC becomes the same picture in WebP every time")
    func transparentHEICToWebP() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("cutout.heic")
        try Self.write(Self.cutOut(width: 320, height: 240), to: source, type: .heic)

        var settings = CompressionSettings()
        settings.outputImageFormat = .webp
        settings.quality = 95
        for round in 1...12 {
            let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
            let pixels = try Self.pixels(of: result.outputURL)
            #expect(pixels.isClose(to: [0, 0, 0, 0], at: (10, 10)), "round \(round): \(pixels[10, 10])")
            #expect(pixels.isClose(to: [230, 26, 26, 255], at: (160, 120)), "round \(round): \(pixels[160, 120])")
        }
    }

    /// WebP files made here carry no colour profile, so the numbers have to be sRGB.
    @Test("Pictures in wider colours keep their colour in WebP",
          arguments: ["public.heic", "public.avif", "public.png", "public.jpeg"], [nil, 160])
    func wideColourToWebP(identifier: String, maxWidth: Int?) async throws {
        let type = try #require(UTType(identifier))
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(identifier) == true else { return }
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("wide.\(type.preferredFilenameExtension ?? "x")")
        try Self.write(Self.cutOut(width: 320, height: 240, space: CGColorSpace.displayP3), to: source, type: type)
        let original = try Self.pixels(of: source)

        var settings = CompressionSettings()
        settings.outputImageFormat = .webp
        settings.quality = 95
        settings.maxWidth = maxWidth
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        let middle = pixels[pixels.width / 2, pixels.height / 2]
        #expect(pixels.isClose(to: original[160, 120], at: (pixels.width / 2, pixels.height / 2)), "\(middle)")
    }

    @Test("A greyscale picture with transparency is not written as a blank one",
          arguments: [OutputImageFormat.heic, .avif])
    func greyscaleTransparency(format: OutputImageFormat) async throws {
        guard OutputImageFormat.available.contains(format) else { return }
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("grey.png")
        // Two bytes a pixel: grey, then opacity. The left half is transparent.
        let bytes = (0..<64 * 64).flatMap { $0 % 64 < 32 ? [0, 0] : [90, 255] as [UInt8] }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(
            width: 64, height: 64, bitsPerComponent: 8, bitsPerPixel: 16, bytesPerRow: 128,
            space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        try Self.write(image, to: source, type: .png)

        var settings = CompressionSettings()
        settings.outputImageFormat = format
        settings.quality = 90
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        #expect(pixels[8, 32][3] <= 4, "\(pixels[8, 32])")
        #expect(pixels.isClose(to: [90, 90, 90, 255], at: (56, 32)), "\(pixels[56, 32])")
    }

    @Test("A transparent picture with 10 bits per colour keeps its colours and is not written as a blank one",
          arguments: ["public.heic", "public.avif"], [true, false])
    func deepTransparency(identifier: String, wide: Bool) async throws {
        let type = try #require(UTType(identifier))
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(identifier) == true else { return }
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // AVIF only goes wrong from about a megapixel. The red of Display P3 is outside
        // sRGB, and sRGB itself takes another way to WebP.
        let side = 1100, name = wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB, space = CGColorSpace(name: name)!
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 16, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        ))
        context.setFillColor(try #require(CGColor(colorSpace: space, components: [1, 0, 0, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 350, height: side))
        context.setFillColor(try #require(CGColor(colorSpace: space, components: [0.9, 0.6, 0.3, 0.5])))
        context.fill(CGRect(x: 750, y: 0, width: 350, height: side))
        // Nothing in the middle, which must not be taken for a file without pixels.
        let source = dir.appendingPathComponent("deep.\(type.preferredFilenameExtension ?? "heic")")
        try Self.write(try #require(context.makeImage()), to: source, type: type)
        let wanted = try Self.pixels(of: source)
        #expect(wanted[550, 550][3] <= 4 && wanted[175, 550][3] == 255 && abs(wanted[900, 550][3] - 128) <= 4)

        for format in OutputImageFormat.available where format.supportsAlpha && (wide ? format != .ico : [.webp, .avif].contains(format)) {
            var settings = CompressionSettings()
            settings.outputImageFormat = format
            settings.quality = 95
            let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
            let pixels = try Self.pixels(of: result.outputURL)
            #expect(pixels[550, 550][3] <= 4, "\(format): \(pixels[550, 550])")
            for x in [175, 900] {
                #expect(pixels.isClose(to: wanted[x, 550], at: (x, 550)), "\(format): \(pixels[x, 550]), not \(wanted[x, 550])")
            }
            if format != .webp {    // which has no room for them
                let written = try #require(CGImageSourceCreateWithURL(result.outputURL as CFURL, nil)
                    .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
                #expect(written.colorSpace?.name == name && written.bitsPerComponent > 8, "\(format)")
            }
        }
    }

    @Test("A HEIC or AVIF that is damaged fails instead of coming out blank",
          arguments: ["public.heic", "public.avif"])
    func damagedPicture(identifier: String) async throws {
        let type = try #require(UTType(identifier))
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(identifier) == true else { return }
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("cut.\(type.preferredFilenameExtension ?? "heic")")
        try Self.write(Self.noise(width: 640, height: 480), to: source, type: type)
        let whole = try Data(contentsOf: source)
        try whole.prefix(whole.count / 2).write(to: source)

        for format in OutputImageFormat.available {
            var settings = CompressionSettings()
            settings.outputImageFormat = format
            await #expect(throws: ProcessingFailure.cannotDecodeImage, "\(format)") {
                try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
            }
        }
        #expect(try Self.fileNames(in: dir) == [source.lastPathComponent])
    }

    @Test("Transparent pictures are resized, and stay transparent",
          arguments: ["public.heic", "public.avif"])
    func transparentPicturesAreResized(identifier: String) async throws {
        let type = try #require(UTType(identifier))
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(identifier) == true else { return }
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("cutout.\(type.preferredFilenameExtension ?? "heic")")
        try Self.write(Self.cutOut(width: 320, height: 240, space: CGColorSpace.displayP3), to: source, type: type)

        var settings = CompressionSettings()
        settings.outputImageFormat = .png
        settings.maxWidth = 200
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        #expect(pixels.width == 200 && pixels.height == 150)
        #expect(pixels.isClose(to: [0, 0, 0, 0], at: (5, 5)), "\(pixels[5, 5])")
        #expect(pixels[100, 75][3] == 255)
        // Resizing keeps the wide colours of the original.
        let written = try #require(CGImageSourceCreateWithURL(result.outputURL as CFURL, nil))
        let space = CGImageSourceCreateImageAtIndex(written, 0, nil)?.colorSpace?.name
        #expect(space == CGColorSpace.displayP3, "\(String(describing: space))")
    }

    @Test("Transparency turns white in a JPEG, whatever the picture came from",
          arguments: [UTType.heic, .png], [nil, 200])
    func transparencyTurnsWhiteInJPEG(type: UTType, maxWidth: Int?) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("cutout.\(type.preferredFilenameExtension ?? "png")")
        try Self.write(Self.cutOut(width: 320, height: 240), to: source, type: type)

        var settings = CompressionSettings()
        settings.outputImageFormat = .jpeg
        settings.quality = 95
        settings.maxWidth = maxWidth
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        #expect(pixels.width == maxWidth ?? 320)
        #expect(pixels.isClose(to: [255, 255, 255, 255], at: (10, 10)), "\(pixels[10, 10])")
        #expect(pixels.isClose(to: [230, 26, 26, 255], at: (pixels.width / 2, pixels.height / 2)))
    }

    @Test("A 16-bit picture stays transparent when it is resized", arguments: [UTType.png, .tiff])
    func deepTransparencySurvivesResizing(type: UTType) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("deep.\(type.preferredFilenameExtension ?? "png")")
        try Self.write(Self.cutOut(width: 320, height: 240, bits: 16), to: source, type: type)

        var settings = CompressionSettings()
        settings.outputImageFormat = .png
        settings.maxWidth = 200
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        #expect(pixels.width == 200 && pixels.height == 150)
        #expect(pixels.isClose(to: [0, 0, 0, 0], at: (5, 5)), "\(pixels[5, 5])")
        #expect(pixels.isClose(to: [230, 26, 26, 255], at: (100, 75)), "\(pixels[100, 75])")
    }

    @Test("A panorama longer than 10,000 pixels keeps its size", arguments: [(10_400, 60), (60, 10_400)])
    func panoramasKeepTheirSize(width: Int, height: Int) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("panorama.png")
        try Self.writePicture(to: source, width: width, height: height, type: .png)

        var settings = CompressionSettings()
        settings.outputImageFormat = .jpeg
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        #expect(pixels.width == width && pixels.height == height, "\(pixels.width) × \(pixels.height)")
    }

    @Test("A picture too long for WebP says so, unless a maximum width makes it fit")
    func tooLongForWebP() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("panorama.png")
        try Self.writePicture(to: source, width: 16_400, height: 40, type: .png)

        var settings = CompressionSettings()
        settings.outputImageFormat = .webp
        let tooWide = settings
        await #expect(throws: ProcessingFailure.tooLargeForWebP) {
            try await ImageProcessor().process(MediaItem(url: source), settings: tooWide, progress: { _ in })
        }
        #expect(try Self.fileNames(in: dir) == ["panorama.png"])

        settings.maxWidth = 12_000
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        #expect(try Self.pixels(of: result.outputURL).width == 12_000)
    }

    @Test("Every format can be written at 100% quality", arguments: OutputImageFormat.available)
    func fullQualityWorks(format: OutputImageFormat) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("cutout.png")
        try Self.write(Self.cutOut(width: 320, height: 240), to: source, type: .png)

        var settings = CompressionSettings()
        settings.outputImageFormat = format
        settings.quality = 100
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        #expect(result.compressedSize > 0)
        #expect(try Self.pixels(of: result.outputURL).width > 0)
    }

    @Test("An image watermark that cannot be read fails the file instead of leaving it out",
          arguments: ["none chosen", "deleted", "not a picture"], [false, true])
    func unreadableWatermark(problem: String, tiled: Bool) async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("photo.png")
        try Self.writePicture(to: source, width: 64, height: 48, type: .png)
        let mark = dir.appendingPathComponent("mark.png")
        if problem == "not a picture" { try Data("no picture".utf8).write(to: mark) }
        let before = try Self.fileNames(in: dir)

        var settings = CompressionSettings()
        settings.outputImageFormat = .png
        settings.watermark.mode = .image
        settings.watermark.tileEnabled = tiled
        settings.watermark.imageSettings.imageURL = problem == "none chosen" ? nil : mark
        let unreadable = settings
        await #expect(throws: ProcessingFailure.watermarkImageUnreadable) {
            try await ImageProcessor().process(MediaItem(url: source), settings: unreadable, progress: { _ in })
        }
        #expect(try Self.fileNames(in: dir) == before)

        // The same settings with a readable picture do put it on.
        try? FileManager.default.removeItem(at: mark)
        try Self.write(Self.cutOut(width: 40, height: 40), to: mark, type: .png)
        settings.watermark.imageSettings = .init(imageURL: mark, sizePercent: 80)
        settings.watermark.anchor = .center
        settings.watermark.opacity = 100
        let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        let pixels = try Self.pixels(of: result.outputURL)
        let marked = (0..<64 * 48).filter { pixels[$0 % 64, $0 / 64][0] > 200 }.count   // the photo itself is dark
        #expect(marked > 50, "\(marked) pixels")
    }

    // MARK: - Measured size

    @Test("The list reads a photo once, and again only when it is added again")
    @MainActor
    func listCopyIsKept() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("photo.png")
        try Self.writePicture(to: url, width: 400, height: 200, type: .png)
        let item = MediaItem(url: url)
        #expect(MediaThumbnail.keptListCopy(of: item) == nil)
        let first = try #require(await MediaThumbnail.listCopy(of: item))
        #expect(first.size == NSSize(width: 72, height: 36))

        // Edited since: the row that is there keeps its copy, a new one is read afresh.
        try FileManager.default.removeItem(at: url)
        try Self.writePicture(to: url, width: 200, height: 400, type: .png)
        #expect(await MediaThumbnail.listCopy(of: item) === first)
        #expect(MediaThumbnail.keptListCopy(of: item) === first)
        let again = try #require(await MediaThumbnail.listCopy(of: MediaItem(url: url)))
        #expect(again.size == NSSize(width: 36, height: 72))
    }

    @Test("A row that is gone before its turn reads nothing, and gets its copy when it comes back")
    @MainActor
    func cancelledListCopy() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("photo.png")
        try Self.writePicture(to: url, width: 400, height: 200, type: .png)
        let item = MediaItem(url: url)

        let gone = Task { await MediaThumbnail.listCopy(of: item) }
        gone.cancel()   // before it has started: this test holds the main actor
        #expect(await gone.value == nil)
        #expect(MediaThumbnail.keptListCopy(of: item) == nil)
        #expect(await MediaThumbnail.listCopy(of: item) != nil)
    }

    @Test("The measured size is exactly what the conversion produces, and leaves nothing behind")
    func measuredSizeMatchesOutput() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Wider than the preview copy, which is where the two used to differ.
        let source = dir.appendingPathComponent("measured-\(UUID().uuidString).jpg")
        try Self.writePicture(to: source, width: 2000, height: 1500, type: .jpeg)
        let item = MediaItem(url: source)

        var settings = CompressionSettings()
        settings.outputImageFormat = .webp
        settings.quality = 70
        let measured = try await ImageProcessingService().measureOutputSize(sourceURL: source, settings: settings)
        #expect(try Self.fileNames(in: dir) == [source.lastPathComponent])
        let stem = source.deletingPathExtension().lastPathComponent
        #expect(try !Self.fileNames(in: FileService.tempDirectory).contains { $0.hasPrefix(stem) })

        let result = try await ImageProcessor().process(item, settings: settings, progress: { _ in })
        #expect(measured > 0)
        #expect(measured == result.compressedSize)
    }

    @Test("A cancelled measurement does no work")
    func cancelledMeasurementStops() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            // Would fail with `cannotReadImage` if it got as far as opening the file.
            return try await ImageProcessingService().measureOutputSize(
                sourceURL: URL(fileURLWithPath: "/nonexistent.jpg"), settings: CompressionSettings()
            )
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Images that have to run alone are not measured for the preview")
    func largeImagesAreNotMeasured() throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let small = dir.appendingPathComponent("small.png")
        try Self.writePicture(to: small, width: 64, height: 48, type: .png)
        let large = dir.appendingPathComponent("large.jpg")
        try Self.writePicture(to: large, width: 6400, height: 4800, type: .jpeg)   // 30.7 MP
        let raw = dir.appendingPathComponent("photo.dng")
        try Data().write(to: raw)

        let settings = CompressionSettings()
        #expect(ImageProcessor().canMeasureOutputSize(of: MediaItem(url: small), settings: settings))
        #expect(!ImageProcessor().canMeasureOutputSize(of: MediaItem(url: large), settings: settings))
        #expect(!ImageProcessor().canMeasureOutputSize(of: MediaItem(url: raw), settings: settings))
    }

    // MARK: - Several at once

    @Test("Two sources that share a name convert at the same time without fighting over the output")
    func sameStemConvertsConcurrently() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Both become `IMG_1_jetiny.jpg` unless one of them steps aside.
        let sources = ["IMG_1.jpeg", "IMG_1.jpg"].map { dir.appendingPathComponent($0) }
        try Self.writePicture(to: sources[0], width: 2000, height: 1500, type: .jpeg)
        try FileManager.default.copyItem(at: sources[0], to: sources[1])
        let items = sources.map { MediaItem(url: $0) }

        let processor = ImageProcessor()
        var failures: [String] = []

        for round in 1...10 {
            let out = dir.appendingPathComponent("round-\(round)")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var settings = CompressionSettings()
            settings.outputImageFormat = .jpeg
            settings.outputDirectoryURL = out
            let roundSettings = settings

            await withTaskGroup(of: String?.self) { group in
                for item in items {
                    group.addTask {
                        do {
                            _ = try await processor.process(item, settings: roundSettings, progress: { _ in })
                            return nil
                        } catch {
                            return "round \(round), \(item.fileName): \(error.localizedDescription)"
                        }
                    }
                }
                for await failure in group {
                    if let failure { failures.append(failure) }
                }
            }
            #expect(try Self.fileNames(in: out) == ["IMG_1_jetiny.jpg", "IMG_1_jetiny_1.jpg"])
        }

        #expect(failures.isEmpty, "\(failures.count) conversions failed: \(failures)")
    }

    @Test("A second image starts while the first is still being converted")
    func imagesOverlap() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let items = try ["first.png", "second.png"].map { name in
            let url = dir.appendingPathComponent(name)
            try Self.writePicture(to: url, width: 64, height: 48, type: .png)
            return MediaItem(url: url)
        }

        // Each conversion reports progress as soon as it starts, and is held there
        // until the other one has started too. If they can only run one after the
        // other, the first waits for a start that cannot come and times out.
        let started = [DispatchSemaphore(value: 0), DispatchSemaphore(value: 0)]
        let processor = ImageProcessor()

        let overlapped = try await withThrowingTaskGroup(of: Bool.self) { group in
            for index in items.indices {
                group.addTask {
                    let met = Flag()
                    _ = try await processor.process(items[index], settings: CompressionSettings()) { value in
                        guard value <= 0.1 else { return }
                        started[index].signal()
                        met.value = started[1 - index].wait(timeout: .now() + 5) == .success
                    }
                    return met.value
                }
            }
            return try await group.reduce(true) { $0 && $1 }
        }

        #expect(overlapped, "images were converted one after the other")
    }

    @Test("AVIF, and HEIC from a large image, are converted one at a time",
          arguments: [(OutputImageFormat.avif, 64, 48), (.heic, 4000, 2600)])
    func costlyFormatsDoNotOverlap(format: OutputImageFormat, width: Int, height: Int) async throws {
        guard OutputImageFormat.available.contains(format) else { return }   // this system cannot write it
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = dir.appendingPathComponent("0.jpg")
        try Self.writePicture(to: first, width: width, height: height, type: .jpeg)
        let sources = [first] + (1..<3).map { dir.appendingPathComponent("\($0).jpg") }
        for copy in sources.dropFirst() { try FileManager.default.copyItem(at: first, to: copy) }

        var settings = CompressionSettings()
        settings.outputImageFormat = format
        let batchSettings = settings
        let processor = ImageProcessor()
        let running = Running()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for source in sources {
                group.addTask {
                    _ = try await processor.process(MediaItem(url: source), settings: batchSettings) { value in
                        if value <= 0.1 {
                            running.begin()
                            usleep(50_000)   // long enough for another one to get in, if it can
                        } else if value >= 1 {
                            running.end()
                        }
                    }
                }
            }
            try await group.waitForAll()
        }

        #expect(running.peak == 1, "\(running.peak) ran at once")
    }

    // MARK: - Tiled watermarks

    private static func tiled(width: Int, height: Int, rotation: Double) throws -> Pixels {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var settings = WatermarkSettings()
        settings.mode = .text
        settings.tileEnabled = true
        settings.rotation = rotation
        settings.textSettings.fontSize = 150
        let marked = try WatermarkService.applyWatermark(to: #require(context.makeImage()), settings: settings)
        return Pixels(
            width: width, height: height,
            bytes: try WebPAnimationSink.straightRGBA(marked, width: width, height: height)
        )
    }

    @Test("A tiled watermark on a long, narrow picture does not take forever")
    func tilesOnANarrowPicture() throws {
        let clock = ContinuousClock()
        let time = try clock.measure { _ = try Self.tiled(width: 1000, height: 10, rotation: 30) }
        #expect(time < .seconds(1))
    }

    @Test("Tiled watermarks reach all the way to the edges", arguments: [0.0, 45, -20, 90])
    func tilesReachTheEdges(rotation: Double) throws {
        // The pattern starts from the middle and goes by the shorter side. So it is the
        // same in the taller picture, where these edges are not edges.
        let square = try Self.tiled(width: 300, height: 300, rotation: rotation)
        let tall = try Self.tiled(width: 300, height: 900, rotation: rotation)
        let middle = Array(tall.bytes[300 * 300 * 4..<600 * 300 * 4])
        #expect(square.bytes == middle)
        #expect(Set(square.bytes).count > 10, "there is something on it")
    }

    /// Counts how many conversions are under way.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private(set) var peak = 0

        func begin() {
            lock.lock(); defer { lock.unlock() }
            count += 1
            peak = max(peak, count)
        }

        func end() {
            lock.lock(); defer { lock.unlock() }
            count -= 1
        }
    }

    /// Written and read by one conversion only, in order.
    private final class Flag: @unchecked Sendable {
        var value = false
    }
}
