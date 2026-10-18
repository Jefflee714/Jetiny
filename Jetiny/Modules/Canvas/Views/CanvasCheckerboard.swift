import AppKit
import SwiftUI

/// Transparency, shown the way every image editor shows it.
///
/// Without it a transparent PNG and a white one look identical on screen — which
/// is exactly the mistake this module warns about elsewhere.
///
/// Drawn as one cached bitmap tiled by the compositor, **not** as a `Canvas`
/// filling a rectangle per square. The `Canvas` version was fine for a single
/// preview and expensive for a grid: every tile redrew its entire checkerboard
/// on every layout pass, so dragging the splitter re-rasterised thirty of them
/// per frame. That is what made the drag stutter.
struct CanvasCheckerboard: View {
    var square: CGFloat = 8

    var body: some View {
        Image(nsImage: Self.tile(square: square))
            .resizable(resizingMode: .tile)
    }

    /// One bitmap per square size — there are only ever two in this module.
    @MainActor private static var cache: [CGFloat: NSImage] = [:]

    @MainActor
    private static func tile(square: CGFloat) -> NSImage {
        if let cached = cache[square] { return cached }

        let side = max(square, 1) * 2
        let image = NSImage(size: CGSize(width: side, height: side))

        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: side, height: side)).fill()
        NSColor.gray.withAlphaComponent(0.25).setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: square, height: square)).fill()
        NSBezierPath(rect: CGRect(x: square, y: square, width: square, height: square)).fill()
        image.unlockFocus()

        cache[square] = image
        return image
    }
}
