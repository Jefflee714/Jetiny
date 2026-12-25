import CoreGraphics

/// Works out where one image goes on a fixed-size canvas.
///
/// Pure arithmetic: no file system, no Core Graphics drawing, no settings
/// objects. That is deliberate — this is the part that decides whether a wall of
/// thirty vendor logos looks even, and it is the only part that can be checked
/// by assertion rather than by eye.
///
/// The model, in order:
///
///   1. **Padding** carves a *safe box* out of the canvas. It drives the scale.
///   2. The content is scaled to **fit inside** that box — uniformly, so nothing
///      is ever cropped or distorted.
///   3. **Alignment** places it within the box.
///   4. **Overrides** nudge or resize that result for one specific image.
///
/// Coordinates are top-left origin, y downwards. See `CanvasGeometry`.
enum CanvasLayout {

    /// Where the content lands, plus what the user sees reported back.
    struct Placement: Sendable, Equatable {
        /// The content's frame on the canvas, top-left origin.
        let rect: CGRect

        /// Total scale applied to the content. Greater than 1 means the source
        /// is being enlarged, which is worth warning about — a raster logo blown
        /// up much past 2× is visibly soft on a brand wall.
        let scale: Double

        /// The whitespace that ended up on each side. A readout, not an input.
        let margins: EdgeMargins

        /// Nothing was placed: the content had no area.
        var isDegenerate: Bool { rect.width <= 0 || rect.height <= 0 }
    }

    /// Place `content` (already trimmed of its own whitespace) on `canvas`.
    ///
    /// Total by construction — every combination of inputs returns something
    /// finite, including padding larger than the canvas and zero-sized content.
    /// The UI still has to stop the user reaching those, but a malformed image
    /// must not be able to produce `NaN` and have it reach a drawing call.
    static func place(
        content: CGSize,
        in canvas: CGSize,
        padding: EdgeInsetsPx,
        alignment: CanvasAlignment,
        allowUpscale: Bool,
        ownSizeScale: Double = 1,
        override: ItemOverride = .none
    ) -> Placement {

        // Guard the inputs before any division.
        guard canvas.width >= 1, canvas.height >= 1,
              canvas.width.isFinite, canvas.height.isFinite,
              content.width > 0, content.height > 0,
              content.width.isFinite, content.height.isFinite
        else {
            return degenerate(in: canvas)
        }

        let safe = safeBox(in: canvas, padding: padding)

        // Contain: the tighter of the two ratios, so the content fits both ways.
        let containScale = min(safe.width / content.width, safe.height / content.height)

        // Without upscaling, a logo smaller than the safe box keeps its own size
        // rather than being blown up to fill it.
        let baseScale = allowUpscale ? containScale : min(containScale, ownSizeScale)
        let scale = baseScale * (override.scale ?? 1.0)

        guard scale.isFinite, scale > 0 else { return degenerate(in: canvas) }

        let size = CGSize(width: content.width * scale, height: content.height * scale)

        let x = safe.minX
            + (safe.width - size.width) * alignment.horizontalFraction
            + (override.offsetX ?? 0)
        let y = safe.minY
            + (safe.height - size.height) * alignment.verticalFraction
            + (override.offsetY ?? 0)

        let rect = CGRect(x: x, y: y, width: size.width, height: size.height)

        return Placement(
            rect: rect,
            scale: scale,
            margins: EdgeMargins(
                top: rect.minY,
                left: rect.minX,
                bottom: canvas.height - rect.maxY,
                right: canvas.width - rect.maxX
            )
        )
    }

    /// The rectangle left after padding, clamped to stay inside the canvas.
    ///
    /// Padding wider than the canvas is nonsense the UI should prevent, but the
    /// answer here is a squeezed box rather than a negative one — a negative
    /// width would invert the scale and mirror the image.
    static func safeBox(in canvas: CGSize, padding: EdgeInsetsPx) -> CGRect {
        let width = max(1, canvas.width - Double(padding.horizontal))
        let height = max(1, canvas.height - Double(padding.vertical))
        let x = min(Double(padding.left), canvas.width - width)
        let y = min(Double(padding.top), canvas.height - height)
        return CGRect(x: max(0, x), y: max(0, y), width: width, height: height)
    }

    private static func degenerate(in canvas: CGSize) -> Placement {
        let width = max(0, canvas.width)
        let height = max(0, canvas.height)
        return Placement(
            rect: .zero,
            scale: 0,
            margins: EdgeMargins(top: 0, left: 0, bottom: height, right: width)
        )
    }
}
