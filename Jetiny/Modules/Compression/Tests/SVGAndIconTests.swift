import AppKit
import Testing
import Foundation
import CoreGraphics
import ImageIO
import Network
import UniformTypeIdentifiers
@testable import Jetiny

/// SVG as a source and ICO as an output, converted for real and read back.
struct SVGAndIconTests {

    // MARK: - Fixtures

    private struct FixtureError: Error {}

    /// A folder with one source file in it, removed again afterwards.
    private final class Workspace {
        let folder: URL
        let source: URL

        init(_ name: String, _ data: Data) throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("jetiny-svg-\(UUID().uuidString)")
            source = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: source)
        }

        convenience init(svg: String) throws { try self.init("x.svg", Data(svg.utf8)) }

        deinit { try? FileManager.default.removeItem(at: folder) }

        var fileNames: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) ?? []
        }

        func convert(_ change: (inout CompressionSettings) -> Void) async throws -> ProcessingResult {
            var settings = CompressionSettings()
            change(&settings)
            return try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
        }
    }

    private static func svg(_ attributes: String, _ body: String) -> String {
        "<svg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' \(attributes)>\(body)</svg>"
    }

    /// Opaque red on the left half, nothing on the right.
    private static func png(width: Int, height: Int, filled: Double = 0.5) throws -> Data {
        let data = NSMutableData()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw FixtureError() }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: Double(width) * filled, height: Double(height)))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError() }
        return data as Data
    }

    /// Straight RGBA pixels, addressed from the top left.
    private struct Pixels {
        let width: Int, height: Int
        private var bytes: [UInt8]

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = CGContext(
                data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }

        init(_ url: URL) throws {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw FixtureError() }
            self.init(image)
        }

        /// At a position given as a fraction of the size.
        func at(_ x: Double, _ y: Double) -> [Int] {
            let column = min(Int(x * Double(width)), width - 1), row = min(Int(y * Double(height)), height - 1)
            let start = (row * width + column) * 4
            return bytes[start..<start + 4].map(Int.init)
        }

        func alpha(row: Int, column: Int) -> UInt8 { bytes[(row * width + column) * 4 + 3] }

        func isClose(_ x: Double, _ y: Double, to colour: [Int]) -> Bool {
            zip(at(x, y), colour).allSatisfy { abs($0 - $1) <= 12 }
        }
    }

    // MARK: - ICO

    @Test("An ICO holds the chosen sizes that fit, square, with the picture centred and undistorted")
    func iconHoldsFittingSizes() async throws {
        let work = try Workspace("logo.png", Self.png(width: 100, height: 60, filled: 1))
        let result = try await work.convert {
            $0.outputImageFormat = .ico
            $0.iconSizes = [16, 48, 128]
        }
        #expect(result.outputURL.lastPathComponent == "logo_jetiny.ico")

        let icons = try IconEncoder.read(result.outputURL)
        #expect(icons.map(\.width) == [16, 48])
        #expect(icons.map(\.height) == [16, 48])
        for icon in icons {
            let pixels = Pixels(icon)
            let filledRows = (0..<icon.height).filter { pixels.alpha(row: $0, column: icon.width / 2) > 127 }
            #expect(abs(Double(filledRows.count) - Double(icon.height) * 0.6) <= 1)
            #expect(abs(filledRows.first! - (icon.height - 1 - filledRows.last!)) <= 1)
            #expect(pixels.isClose(0.02, 0.5, to: [255, 0, 0, 255]))
            #expect(pixels.isClose(0.98, 0.5, to: [255, 0, 0, 255]))
            #expect(pixels.at(0.5, 0)[3] == 0)
        }
    }

    @Test("Transparency survives in every size of an ICO")
    func iconKeepsTransparency() async throws {
        let work = try Workspace("logo.png", Self.png(width: 300, height: 300))
        let result = try await work.convert {
            $0.outputImageFormat = .ico
            $0.iconSizes = Set(IconEncoder.sizes)
        }
        let icons = try IconEncoder.read(result.outputURL)
        #expect(icons.map(\.width) == IconEncoder.sizes)
        for icon in icons {
            #expect(Pixels(icon).isClose(0.2, 0.5, to: [255, 0, 0, 255]))
            #expect(Pixels(icon).at(0.8, 0.5)[3] == 0)
        }
    }

    @Test("When no chosen size fits, the conversion fails and leaves nothing behind")
    func iconWithoutUsableSize() async throws {
        let work = try Workspace("logo.png", Self.png(width: 100, height: 60))
        await #expect(throws: ProcessingFailure.noIconSizeFits) {
            try await work.convert {
                $0.outputImageFormat = .ico
                $0.iconSizes = [256]
            }
        }
        #expect(work.fileNames == ["logo.png"])
    }

    // MARK: - SVG size

    @Test("A 24 × 24 SVG becomes a 1024 × 1024 PNG with a transparent background")
    func svgToPNG() async throws {
        let work = try Workspace(svg: Self.svg("width='24' height='24' viewBox='0 0 24 24'", "<circle cx='12' cy='12' r='6' fill='red'/>"))
        let before = try Data(contentsOf: work.source)
        let result = try await work.convert { $0.outputImageFormat = .png }

        let pixels = try Pixels(result.outputURL)
        #expect(pixels.width == 1024 && pixels.height == 1024)
        #expect(pixels.isClose(0.5, 0.5, to: [255, 0, 0, 255]))
        #expect(pixels.at(0, 0)[3] == 0)
        #expect(try Data(contentsOf: work.source) == before)
        #expect(work.fileNames == ["x.svg", "x_jetiny.png"])
    }

    @Test("An SVG fills every ICO size, however small its own size is")
    func svgToIcon() async throws {
        let work = try Workspace(svg: Self.svg("width='24' height='12' viewBox='0 0 24 12'", "<rect width='24' height='12' fill='blue'/>"))
        let result = try await work.convert {
            $0.outputImageFormat = .ico
            $0.iconSizes = Set(IconEncoder.sizes)
        }
        let icons = try IconEncoder.read(result.outputURL)
        #expect(icons.map(\.width) == IconEncoder.sizes)
        for icon in icons {
            #expect(Pixels(icon).isClose(0.5, 0.5, to: [0, 0, 255, 255]))
            #expect(Pixels(icon).at(0.5, 0.05)[3] == 0)
        }
    }

    @Test("The height follows the proportions, whichever way the SVG states them", arguments: [
        ("viewBox='0 0 200 100'", 512),
        ("width='100' viewBox='0 0 200 100'", 512),
        ("height='100' viewBox='0 0 200 100'", 512),
        ("height='1em' viewBox='0 0 512 256'", 512),
        ("width='100%' height='100%' viewBox='0 0 200 100'", 512),
        ("width='20mm' height='10mm'", 512),
        ("viewBox='-50 -50 100 200'", 2048),
    ])
    func svgProportions(attributes: String, height: Int) async throws {
        let work = try Workspace(svg: Self.svg(attributes, "<rect x='-500' y='-500' width='2000' height='2000' fill='red'/>"))
        let pixels = try Pixels(try await work.convert { $0.outputImageFormat = .png }.outputURL)
        #expect(pixels.width == 1024 && pixels.height == height)
        // Filled to the corners: not letterboxed inside some other shape.
        #expect(pixels.isClose(0, 0, to: [255, 0, 0, 255]) && pixels.isClose(1, 1, to: [255, 0, 0, 255]))
    }

    @Test("The SVG width decides the output size, and a smaller maximum width still wins")
    func svgWidthSetting() async throws {
        let work = try Workspace(svg: Self.svg("viewBox='0 0 2 1'", "<rect width='2' height='1'/>"))
        let wide = try Pixels(try await work.convert { $0.outputImageFormat = .png; $0.svgWidth = 3000 }.outputURL)
        #expect(wide.width == 3000 && wide.height == 1500)
        let limited = try Pixels(try await work.convert {
            $0.outputImageFormat = .png; $0.svgWidth = 3000; $0.maxWidth = 200
        }.outputURL)
        #expect(limited.width == 200 && limited.height == 100)
    }

    @Test("A large SVG output is declared as costly as an image of that size")
    func svgCost() throws {
        let work = try Workspace(svg: Self.svg("viewBox='0 0 1 1'", ""))
        let item = MediaItem(url: work.source)
        var settings = CompressionSettings()
        #expect(ImageProcessor().cost(for: item, settings: settings) == .light)
        settings.svgWidth = 4_000
        #expect(ImageProcessor().cost(for: item, settings: settings) == .heavy)
        settings.outputImageFormat = .ico
        #expect(ImageProcessor().cost(for: item, settings: settings) == .light)
    }
}

// MARK: - What is drawn

extension SVGAndIconTests {

    @Test("An SVG converts to every format on offer", arguments: OutputImageFormat.available)
    func svgToEveryFormat(format: OutputImageFormat) async throws {
        let work = try Workspace(svg: Self.svg("viewBox='0 0 100 50'", """
            <rect width='50' height='50' fill='#e02020'/>
            <rect x='50' width='25' height='50' fill='#e02020' fill-opacity='.5'/>
            """))
        let result = try await work.convert { $0.outputImageFormat = format; $0.iconSizes = [256]; $0.quality = 95 }
        let pixels = try Pixels(result.outputURL)
        #expect(pixels.width == (format == .ico ? 256 : 1024))
        #expect(pixels.isClose(0.25, 0.5, to: [224, 32, 32, 255]))
        if format.supportsAlpha {
            #expect(pixels.isClose(0.62, 0.5, to: [112, 16, 16, 128]), "\(pixels.at(0.62, 0.5))")
            #expect(pixels.at(0.9, 0.5)[3] <= 2)
        } else {
            #expect(pixels.isClose(0.9, 0.5, to: [255, 255, 255, 255]), "\(pixels.at(0.9, 0.5))")
        }
    }

    /// Each of these comes out wrong, without an error, when `NSImage` draws it.
    @Test("Parts of SVG that are easily lost are drawn", arguments: [
        """
        <mask id='m' style='mask-type:alpha' maskUnits='userSpaceOnUse' x='0' y='0' width='100' height='100'>
        <rect width='100' height='100' fill='black'/></mask>
        <g mask='url(#m)'><rect width='100' height='100' fill='#00ff00'/></g>
        """,
        "<rect width='100' height='100' fill='var(--missing, #00ff00)'/>",
        "<style>:root { --c: #00ff00 } rect { fill: var(--c) }</style><rect width='100' height='100'/>",
        "<rect width='100%' height='100%' fill='#00ff00'/>",
        "<style>@media (prefers-color-scheme: dark) { rect { fill: red } }</style><rect width='100' height='100' fill='#00ff00'/>",
        """
        <foreignObject width='100' height='100'>
        <div xmlns='http://www.w3.org/1999/xhtml' style='height:100px;background:#00ff00'></div></foreignObject>
        """,
    ])
    func svgFeatures(body: String) async throws {
        // Larger than 100 units, so that a percentage taken as a number falls short.
        let work = try Workspace(svg: Self.svg("viewBox='0 0 1000 1000'", "<svg width='1000' height='1000' viewBox='0 0 100 100'>\(body)</svg>"))
        let pixels = try Pixels(try await work.convert { $0.outputImageFormat = .png }.outputURL)
        #expect(pixels.isClose(0.9, 0.9, to: [0, 255, 0, 255]), "\(pixels.at(0.9, 0.9))")
    }

    @Test("Shadows, blend modes and animations come out whole and on a transparent background")
    func svgEffects() async throws {
        let work = try Workspace(svg: Self.svg("viewBox='0 0 100 100'", """
            <filter id='f' x='-1' y='-1' width='4' height='4'><feDropShadow dx='10' dy='0' stdDeviation='0.1' flood-color='#00f'/></filter>
            <rect x='10' y='10' width='20' height='20' fill='#f00' filter='url(#f)'/>
            <rect x='50' y='10' width='20' height='20' fill='#0080ff' style='mix-blend-mode:multiply'/>
            <style>.s { animation: slide 1s linear infinite } @keyframes slide { to { transform: translate(60px) } }</style>
            <rect class='s' x='10' y='60' width='20' height='20' fill='#0a0'/>
            """))
        let pixels = try Pixels(try await work.convert { $0.outputImageFormat = .png }.outputURL)
        #expect(pixels.isClose(0.2, 0.2, to: [255, 0, 0, 255]))
        #expect(pixels.isClose(0.35, 0.2, to: [0, 0, 255, 255]), "shadow: \(pixels.at(0.35, 0.2))")
        #expect(pixels.isClose(0.6, 0.2, to: [0, 128, 255, 255]), "blend: \(pixels.at(0.6, 0.2))")
        #expect(pixels.at(0.9, 0.2)[3] == 0)
        // Caught twice at the same moment, or its edges would come out black.
        let row = (0..<100).map { pixels.at(Double($0) / 100, 0.7) }
        #expect(row.contains { $0[3] == 255 })
        #expect(!row.contains { $0[3] == 255 && $0[1] < 100 }, "animation: smeared")
    }

    // MARK: - Refused

    @Test("An SVG that cannot be converted completely fails and leaves nothing behind", arguments: [
        ("<image href='http://127.0.0.1:9/a.png' width='10' height='10'/>", ProcessingFailure.svgNeedsOtherFiles),
        ("<image xlink:href='photo.png' width='10' height='10'/>", .svgNeedsOtherFiles),
        ("<image href='file:///tmp/a.png' width='10' height='10'/>", .svgNeedsOtherFiles),
        ("<use href='icons.svg#star'/><rect width='5' height='5'/>", .svgNeedsOtherFiles),
        ("<style>@import url(\"theme.css\");</style><rect width='5' height='5'/>", .svgNeedsOtherFiles),
        ("<style>@import 'theme.css';</style><rect width='5' height='5'/>", .svgNeedsOtherFiles),
        ("<rect width='5' height='5' fill='url(other.svg#paint)'/>", .svgNeedsOtherFiles),
        ("<style>@font-face{font-family:F;src:url(f.woff2)}</style><text y='9'>Hi</text>", .svgNeedsOtherFiles),
        ("", .svgIsBlank),
        ("<g><rect width='0' height='0'/></g>", .svgIsBlank),
    ])
    func svgRefused(body: String, reason: ProcessingFailure) async throws {
        let work = try Workspace(svg: Self.svg("viewBox='0 0 10 10'", body))
        for format in [OutputImageFormat.png, .ico] {
            await #expect(throws: reason) { try await work.convert { $0.outputImageFormat = format } }
        }
        #expect(work.fileNames == ["x.svg"])
    }

    @Test("A damaged, empty or absurdly tall SVG fails and leaves nothing behind", arguments: [
        ("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 9 9'><rect width='5' hei", ProcessingFailure.cannotDecodeImage),
        ("not an svg", .cannotDecodeImage),
        ("", .cannotReadImage),
        ("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1 90000'><rect width='1' height='90000'/></svg>", .outputTooLarge),
    ])
    func svgUnreadable(text: String, reason: ProcessingFailure) async throws {
        let work = try Workspace(svg: text)
        await #expect(throws: reason) {
            try await work.convert { $0.outputImageFormat = .png; $0.svgWidth = 4_000 }
        }
        #expect(work.fileNames == ["x.svg"])
    }

    @Test("References that take nothing away from the picture are accepted", arguments: [
        "<a href='https://example.com'><rect width='10' height='10'/></a>",
        "<defs><rect id='r' width='10' height='10'/></defs><use xlink:href='#r'/>",
        "<style>@font-face{font-family:F;src:url(f.woff2)}</style><rect width='10' height='10'/>",
        "<style>/* url(old.png) */</style><rect width='10' height='10'/>",
        "<image width='10' height='10' href='data:image/png;base64,\((try? png(width: 4, height: 4, filled: 1))?.base64EncodedString() ?? "")'/>",
    ])
    func svgAccepted(body: String) async throws {
        let work = try Workspace(svg: Self.svg("viewBox='0 0 10 10'", body))
        let pixels = try Pixels(try await work.convert { $0.outputImageFormat = .png }.outputURL)
        #expect(pixels.at(0.5, 0.5)[3] == 255)
    }

    @Test("A declaration naming an outside file and another text encoding are read correctly")
    func svgWithDeclarations() async throws {
        let text = """
            <?xml version="1.0" encoding="UTF-16"?>
            <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd"
              [<!ENTITY ns "http://www.w3.org/2000/svg">]>
            <svg xmlns="&ns;" viewBox="0 0 20 10"><rect width="20" height="10" fill="red"/></svg>
            """
        let work = try Workspace("x.svg", try #require(text.data(using: .utf16)))
        let pixels = try Pixels(try await work.convert { $0.outputImageFormat = .png }.outputURL)
        #expect(pixels.width == 1024 && pixels.height == 512)
        #expect(pixels.isClose(0.5, 0.5, to: [255, 0, 0, 255]))
    }

    /// Every group doubles the one before it: a trillion rectangles from 3 KB.
    @Test("An SVG that never finishes is given up on, and the next one still works")
    @MainActor func svgThatNeverFinishes() async throws {
        let groups = (1...40).map { "<g id='g\($0)'><use href='#g\($0 - 1)'/><use href='#g\($0 - 1)' x='1'/></g>" }
        let bomb = try Workspace(svg: Self.svg("viewBox='0 0 10 10'", "<rect id='g0' width='1' height='1'/>" + groups.joined()))
        let fine = try Workspace(svg: Self.svg("viewBox='0 0 10 10'", "<rect width='10' height='10'/>"))

        let renderer = SVGRenderer(timeLimit: .seconds(2))
        let start = ContinuousClock.now
        await #expect(throws: ProcessingFailure.self) { try await renderer.draw(bomb.source, at: [.box(64)]) }
        #expect(ContinuousClock.now - start < .seconds(10))
        #expect(try await renderer.draw(fine.source, at: [.box(64)]).first?.width == 64)
    }

    /// The page stays open between files, and the main screen is whichever one was
    /// clicked last. Stripes one pixel wide turn grey when a picture is scaled.
    @Test("Pictures stay sharp when the main screen changes while the page is open")
    @MainActor func svgAcrossScreens() async throws {
        let stripes = stride(from: 0, to: 256, by: 2).map { "<rect x='\($0)' width='1' height='256'/>" }.joined()
        let work = try Workspace(svg: Self.svg(
            "viewBox='0 0 256 256'", "<rect width='256' height='256' fill='#fff'/>" + stripes
        ))
        var scale = NSScreen.main?.backingScaleFactor ?? 1
        let renderer = SVGRenderer(screenScale: { scale })

        for _ in 0..<2 {
            let image = try #require(try await renderer.draw(work.source, at: [.width(256)]).first)
            let pixels = Pixels(image)
            let greys = (0..<256).filter { (13...242).contains(pixels.at((Double($0) + 0.5) / 256, 0.5)[0]) }
            #expect(greys.isEmpty, "\(greys.count) of 256 columns are neither black nor white")
            scale *= 2                                           // From here on, a sharper screen.
        }
    }

    // MARK: - Isolation

    /// These get past the check for references on purpose, so that what is tested is
    /// the drawing itself.
    @Test("Drawing an SVG never opens a connection")
    func svgStaysOffline() async throws {
        let server = try await LocalServer()
        let address = "http://127.0.0.1:\(server.port)"

        let nested = Data(Self.svg("viewBox='0 0 1 1'", "<image href='\(address)/nested.png' width='1' height='1'/>").utf8)
        let work = try Workspace(svg: Self.svg("viewBox='0 0 10 10' onload=\"fetch('\(address)/onload')\"", """
            <script>fetch('\(address)/script'); new Image().src = '\(address)/image'</script>
            <image href='data:image/svg+xml;base64,\(nested.base64EncodedString())' width='5' height='5'/>
            <rect width='10' height='10'/>
            """))
        _ = try await work.convert { $0.outputImageFormat = .png }
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.connections == 0)

        // The server does notice a connection when there is one.
        _ = try? await URLSession(configuration: .ephemeral).data(from: URL(string: address)!)
        #expect(server.connections > 0)
    }

    @Test("Several SVGs converted at once each get their own picture")
    func svgsConcurrently() async throws {
        let works = try (0..<12).map { index in
            try Workspace(svg: Self.svg("viewBox='0 0 10 10'", "<rect width='10' height='10' fill='rgb(\(index * 20),0,0)'/>"))
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, work) in works.enumerated() {
                let source = work.source
                group.addTask {
                    var settings = CompressionSettings()
                    settings.outputImageFormat = .png
                    settings.svgWidth = 64 + index
                    let result = try await ImageProcessor().process(MediaItem(url: source), settings: settings, progress: { _ in })
                    let pixels = try Pixels(result.outputURL)
                    #expect(pixels.width == 64 + index)
                    #expect(pixels.isClose(0.5, 0.5, to: [index * 20, 0, 0, 255]))
                }
            }
            try await group.waitForAll()
        }
    }

    /// Accepts connections on a free local port and counts them.
    private final class LocalServer: @unchecked Sendable {
        private let listener: NWListener
        private let lock = NSLock()
        private var count = 0
        var connections: Int { lock.withLock { count } }
        var port: UInt16 { listener.port!.rawValue }

        init() async throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                self?.lock.withLock { self?.count += 1 }
                connection.cancel()
            }
            listener.start(queue: .global())
            for _ in 0..<200 where listener.port == nil || listener.port == .any {
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        deinit { listener.cancel() }
    }
}
