import AppKit
import CoreGraphics
import WebKit

/// Draws SVG files into bitmaps of a chosen size.
///
/// WebKit does the drawing, so a file comes out the way a browser shows it.
/// `NSImage` opens SVG too, but leaves parts of the format out without saying so:
/// masks that use transparency lose their contents, CSS variables turn black, and
/// lengths in percent are taken as plain numbers. A converted logo with a colour
/// missing looks finished, which makes that worse than not converting it.
///
/// **Nothing is fetched, from the network or from disk.** The SVG is handed over as
/// data and shown as an image, a mode in which browsers run no scripts and load
/// nothing the file refers to. The page around it forbids loading as well. Since
/// whatever a file refers to would therefore be missing from the result, a file
/// that refers to anything outside itself is reported as a failure.
@MainActor
final class SVGRenderer {
    static let shared = SVGRenderer()

    /// How large to draw. The other dimension follows the SVG's proportions.
    enum Target: Sendable {
        case width(Int)
        /// As large as fits in a square with this side.
        case box(Int)
    }

    /// Widest output on offer. Drawing takes about four times the memory of the
    /// finished bitmap, which for a square of this width is 67 MB.
    nonisolated static let maxWidth = 4_096
    private static let maxPixels = maxWidth * maxWidth

    /// A file that keeps WebKit busy longer than this is given up on.
    private let timeLimit: Duration
    /// How long WebKit's helper processes are kept around for the next file.
    private static let idleLimit = Duration.seconds(20)

    private var webView: WKWebView?
    /// Pixels per point of the main screen, asked for when the page is opened.
    /// WebKit settles on it at that moment and keeps it for as long as the page is
    /// there, while the main screen changes as soon as someone clicks on another one.
    private var pageScale: CGFloat = 1
    private let screenScale: () -> CGFloat
    private var idleTimer: Task<Void, Never>?
    /// The most recent job. Each one waits for the one before it, because they all
    /// use the same page, and so that only one drawing is in memory at a time.
    private var lastJob: Task<[CGImage], Error>?

    init(
        timeLimit: Duration = .seconds(15),
        screenScale: @escaping () -> CGFloat = { NSScreen.main?.backingScaleFactor ?? 1 }
    ) {
        self.timeLimit = timeLimit
        self.screenScale = screenScale
    }

    /// Draws the file once for every target, in the order given.
    ///
    /// A call cancelled while waiting for its turn does no work.
    func draw(_ url: URL, at targets: [Target]) async throws -> [CGImage] {
        let previous = lastJob
        let job = Task {
            _ = await previous?.result
            try Task.checkCancellation()
            return try await self.drawNow(url, at: targets)
        }
        lastJob = job
        return try await withTaskCancellationHandler {
            try await job.value
        } onCancel: {
            job.cancel()
        }
    }

    private func drawNow(_ url: URL, at targets: [Target]) async throws -> [CGImage] {
        idleTimer?.cancel()
        defer { startIdleTimer() }

        let svg = try await Self.readFile(url)
        try await openPage()
        let ratio = try await open(svg)
        let sheets = try targets.map { try Self.sheet(for: $0, ratio: ratio) }

        var images: [CGImage] = []
        for sheet in sheets {
            try Task.checkCancellation()
            images.append(try await Self.picture(from: takeSnapshot(of: sheet), sheet: sheet))
        }
        // Judged by the largest drawing: a fine line can vanish at 16 pixels.
        if let largest = images.max(by: { $0.width * $0.height < $1.width * $1.height }),
           await Self.isBlank(largest) {
            throw ProcessingFailure.svgIsBlank
        }
        return images
    }

    /// Puts the SVG into the page and returns its height divided by its width.
    private func open(_ svg: String) async throws -> Double {
        let answer = try await run(Self.openScript, ["svg": svg]) as? [String: Any]
        if answer?["failure"] as? String == "external" { throw ProcessingFailure.svgNeedsOtherFiles }
        guard let ratio = answer?["ratio"] as? Double, ratio > 0, ratio.isFinite else {
            throw ProcessingFailure.cannotDecodeImage
        }
        return ratio
    }

    // MARK: - Transparency

    /// The picture laid out twice, once on black and once on white.
    ///
    /// WebKit photographs a page with its background, never a transparent picture.
    /// What differs between the two copies is what shines through, which gives the
    /// transparency back exactly. Both are taken in one photograph, so that an
    /// animated SVG is caught at the same moment twice.
    private struct Sheet: Sendable {
        /// Of the picture.
        let width: Int, height: Int

        /// Room for one copy. In steps of 8 pixels, because a photograph is measured
        /// in points and has to come out as whole pixels on every kind of screen.
        var cellWidth: Int { max(64, (width + 7) / 8 * 8) }
        var cellHeight: Int { max(64, (height + 7) / 8 * 8) }
        var isSideBySide: Bool { cellWidth < cellHeight }

        var pageWidth: Int { isSideBySide ? cellWidth * 2 : cellWidth }
        var pageHeight: Int { isSideBySide ? cellHeight : cellHeight * 2 }
    }

    private static func sheet(for target: Target, ratio: Double) throws -> Sheet {
        let wanted: Double = switch target {
        case .width(let width): Double(width)
        case .box(let side): ratio > 1 ? Double(side) / ratio : Double(side)
        }
        let width = max(1, wanted.rounded()), height = max(1, (wanted * ratio).rounded())
        guard width * height <= Double(maxPixels) else { throw ProcessingFailure.outputTooLarge }
        return Sheet(width: Int(width), height: Int(height))
    }

    private func takeSnapshot(of sheet: Sheet) async throws -> CGImage {
        _ = try await run(Self.layoutScript, [
            "width": sheet.width, "height": sheet.height,
            "cellWidth": sheet.cellWidth, "cellHeight": sheet.cellHeight,
            "isSideBySide": sheet.isSideBySide
        ])
        let size = CGSize(width: sheet.pageWidth, height: sheet.pageHeight)
        webView?.setFrameSize(size)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: size)
        // One pixel of output for every CSS pixel, whatever screen this Mac has.
        configuration.snapshotWidth = NSNumber(value: size.width / pageScale)

        let snapshot: NSImage = try await waitForWebKit { page, finish in
            page.takeSnapshot(with: configuration) { image, error in
                finish(image.map(Result.success) ?? .failure(error ?? ProcessingFailure.cannotDecodeImage))
            }
        }
        guard let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw ProcessingFailure.cannotDecodeImage
        }
        return image
    }

    private nonisolated static func picture(from snapshot: CGImage, sheet: Sheet) async throws -> CGImage {
        // Bitmaps start at the top, their coordinates at the bottom.
        let top = sheet.height - sheet.pageHeight
        let page = CGRect(x: 0, y: top, width: sheet.pageWidth, height: sheet.pageHeight)
        let second = sheet.isSideBySide
            ? page.offsetBy(dx: CGFloat(-sheet.cellWidth), dy: 0)
            : page.offsetBy(dx: 0, dy: CGFloat(sheet.cellHeight))

        guard let black = bitmap(sheet.width, sheet.height), let white = bitmap(sheet.width, sheet.height) else {
            throw ProcessingFailure.cannotDecodeImage
        }
        black.draw(snapshot, in: page)
        white.draw(snapshot, in: second)
        guard let onBlack = black.data?.assumingMemoryBound(to: UInt8.self),
              let onWhite = white.data?.assumingMemoryBound(to: UInt8.self) else {
            throw ProcessingFailure.cannotDecodeImage
        }
        // On black, a pixel is its colour times its opacity: exactly what this kind
        // of bitmap stores. Only the opacity itself is left to fill in.
        let end = sheet.width * sheet.height * 4
        var pixel = 0
        while pixel < end {
            let dark = onBlack[pixel + 1], light = onWhite[pixel + 1]
            let alpha = light > dark ? 255 - (light - dark) : 255
            onBlack[pixel + 3] = alpha
            // Rounding can leave a colour one step above what its opacity allows.
            if onBlack[pixel] > alpha { onBlack[pixel] = alpha }
            if dark > alpha { onBlack[pixel + 1] = alpha }
            if onBlack[pixel + 2] > alpha { onBlack[pixel + 2] = alpha }
            pixel += 4
        }
        guard let image = black.makeImage() else { throw ProcessingFailure.cannotDecodeImage }
        return image
    }

    private nonisolated static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// Whether nothing can be made out. That includes a picture that is about to
    /// fade in, which is all but invisible at the moment it is caught.
    private nonisolated static func isBlank(_ image: CGImage) async -> Bool {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return false }
        let end = CFDataGetLength(data)
        var alpha = 3
        while alpha < end {
            if bytes[alpha] >= 8 { return false }
            alpha += 4
        }
        return true
    }

    // MARK: - Page

    private func openPage() async throws {
        guard webView == nil else { return }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // Scripts belonging to a page. The ones below are ours and still run.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false

        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 64, height: 64), configuration: configuration)
        pageScale = screenScale()
        // An SVG may carry separate colours for dark mode. The result must not
        // depend on how this Mac happens to be set.
        page.appearance = NSAppearance(named: .aqua)
        page.loadHTMLString(
            """
            <!doctype html><meta http-equiv="Content-Security-Policy" \
            content="default-src 'none'; img-src data:"><body></body>
            """,
            baseURL: nil
        )
        webView = page
        let deadline = ContinuousClock.now + timeLimit
        while page.isLoading {
            guard ContinuousClock.now < deadline,
                  (try? await Task.sleep(for: .milliseconds(5))) != nil else {
                // Not to be left behind half loaded for the next file.
                closePage()
                try Task.checkCancellation()
                throw ProcessingFailure.cannotDecodeImage
            }
        }
    }

    private func closePage() {
        webView = nil
    }

    private func startIdleTimer() {
        idleTimer = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.idleLimit)) != nil else { return }
            self?.closePage()
        }
    }

    /// The script has to return something: WebKit has no way to pass on nothing.
    private func run(_ script: String, _ arguments: [String: Any]) async throws -> Any {
        try await waitForWebKit { page, finish in
            page.callAsyncJavaScript(
                script, arguments: arguments, in: nil, in: .defaultClient, completionHandler: finish
            )
        }
    }

    /// Asks the page for something and waits for the answer, but not forever.
    ///
    /// When it takes too long, or WebKit reports a problem, the page is let go, which
    /// also ends the process that was busy with it. For that to work nothing else
    /// may hold on to the page while waiting, so it is only passed to `request`.
    private func waitForWebKit<Answer>(
        _ request: (WKWebView, @escaping @MainActor (Result<Answer, Error>) -> Void) -> Void
    ) async throws -> Answer {
        do {
            return try await withCheckedThrowingContinuation { continuation in
                guard let webView else {
                    return continuation.resume(throwing: ProcessingFailure.cannotDecodeImage)
                }
                var isWaiting = true
                var timer: Task<Void, Never>?
                let finish: @MainActor (Result<Answer, Error>) -> Void = { result in
                    guard isWaiting else { return }
                    isWaiting = false
                    timer?.cancel()
                    continuation.resume(with: result)
                }
                timer = Task { [timeLimit] in
                    guard (try? await Task.sleep(for: timeLimit)) != nil else { return }
                    finish(.failure(ProcessingFailure.cannotDecodeImage))
                }
                request(webView, finish)
            }
        } catch {
            closePage()
            throw ProcessingFailure.cannotDecodeImage
        }
    }

    // MARK: - File

    private nonisolated static func readFile(_ url: URL) async throws -> String {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw ProcessingFailure.cannotReadImage
        }
        return data.base64EncodedString()
    }
}

// MARK: - Scripts

private extension SVGRenderer {
    /// Checks the file, then puts it in the page and works out its proportions.
    static let openScript = #"""
    const bytes = Uint8Array.from(atob(svg), c => c.charCodeAt(0));

    // The parsed copy is only looked at. A document made this way loads nothing.
    let encoding = 'utf-8';
    if (bytes[0] === 0xFF && bytes[1] === 0xFE) encoding = 'utf-16le';
    else if (bytes[0] === 0xFE && bytes[1] === 0xFF) encoding = 'utf-16be';
    else {
        const head = String.fromCharCode(...bytes.subarray(0, 200));
        encoding = /^[^<]*<\?xml[^>]*\sencoding\s*=\s*["']([\w-]+)["']/.exec(head)?.[1] ?? encoding;
    }
    let text;
    try { text = new TextDecoder(encoding).decode(bytes); }
    catch { text = new TextDecoder().decode(bytes); }
    const file = new DOMParser().parseFromString(text, 'image/svg+xml');

    const isOutside = link => link !== '' && !/^(#|data:)/i.test(link);
    const xlink = 'http://www.w3.org/1999/xlink';
    const drawn = ['http://www.w3.org/2000/svg', 'http://www.w3.org/1999/xhtml'];
    // Links to follow, scripts that never run, and fonts, which are judged below.
    const ignored = ['a', 'script', 'font-face-uri', 'color-profile'];
    const hasText = file.querySelector('text, foreignObject') !== null;
    let css = '';
    for (const node of file.childNodes) {
        if (node.nodeType === Node.PROCESSING_INSTRUCTION_NODE && node.target === 'xml-stylesheet') {
            return { failure: 'external' };
        }
    }
    for (const element of file.querySelectorAll('*')) {
        if (!drawn.includes(element.namespaceURI)) continue;
        if (element.localName === 'style') css += element.textContent + '\n';
        for (const name of ['style', 'fill', 'stroke', 'filter', 'mask', 'clip-path',
                            'marker', 'marker-start', 'marker-mid', 'marker-end']) {
            css += (element.getAttribute(name) ?? '') + '\n';
        }
        if (ignored.includes(element.localName)) continue;
        for (const link of [element.getAttribute('href'), element.getAttributeNS(xlink, 'href'),
                            element.getAttribute('src')]) {
            if (isOutside((link ?? '').trim())) return { failure: 'external' };
        }
    }
    css = css.replace(/\/\*[\s\S]*?\*\//g, '');
    // A font that is not there only matters when something is written with it.
    if (!hasText) css = css.replace(/@font-face\s*\{[^}]*\}/gi, '');
    for (const match of css.matchAll(/(?:url\(|@import)\s*(?:url\(\s*)?["']?([^"')\s]*)/gi)) {
        if (isOutside(match[1])) return { failure: 'external' };
    }

    const image = new Image();
    image.src = 'data:image/svg+xml;base64,' + svg;
    try { await image.decode(); } catch { return { failure: 'unreadable' }; }

    // Laid out at a given width, the height follows the proportions of the file.
    // One without any keeps the same height at every width; it has a default size.
    document.body.replaceChildren(image);
    image.style.cssText = 'position: absolute; height: auto';
    const heightAt = width => {
        image.style.width = width + 'px';
        return image.getBoundingClientRect().height;
    };
    // Wide for precision, unless that makes a tall picture hit the layout's limit.
    const width = [10000, 100, 1].find(width => heightAt(width) < 1e7) ?? 1;
    const height = heightAt(width);
    const isProportional = Math.abs(heightAt(width / 2) * 2 - height) < 1;
    const ratio = isProportional ? height / width : image.naturalHeight / image.naturalWidth;
    globalThis.picture = image;
    return { ratio };
    """#

    /// Lays the picture out as a `Sheet`.
    static let layoutScript = #"""
    const copies = ['#000', '#fff'].map((colour, index) => {
        const cell = document.createElement('div');
        cell.style.cssText = `position: absolute; background: ${colour};
            width: ${cellWidth}px; height: ${cellHeight}px;
            left: ${isSideBySide ? index * cellWidth : 0}px;
            top: ${isSideBySide ? 0 : index * cellHeight}px`;
        // Any opacity short of 1 has the picture finished by itself before it meets
        // the background. Otherwise blend modes in the SVG would mix the two.
        const group = document.createElement('div');
        group.style.cssText = 'opacity: 0.9999';
        const image = globalThis.picture.cloneNode();
        image.style.cssText = `display: block; width: ${width}px; height: ${height}px`;
        group.append(image);
        cell.append(group);
        return cell;
    });
    document.body.replaceChildren(...copies);
    await Promise.all([...document.images].map(image => image.decode()));
    return true;
    """#
}
