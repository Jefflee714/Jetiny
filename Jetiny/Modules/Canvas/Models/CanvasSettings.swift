import Foundation
import CoreGraphics

/// What sits behind the artwork.
///
/// Transparent is the point of the exercise — a logo that can go on any
/// background — but a brand wall sometimes wants the flattened version too, and
/// it costs one fill to offer.
enum CanvasBackground: Sendable, Equatable {
    case transparent
    case solid(red: Double, green: Double, blue: Double)

    static let white = CanvasBackground.solid(red: 1, green: 1, blue: 1)
}

/// The batch rules. One image's departure from them lives in `ItemOverride`.
///
/// A plain `Sendable` value type with no persistence in it: anything that writes
/// to `UserDefaults` belongs in a preferences object, not here. That distinction
/// is not pedantry — a settings struct with `didSet` writing to global storage
/// was a real bug in this app, where copying the value mutated everyone's
/// preferences.
struct CanvasSettings: Sendable, Equatable {

    // MARK: Canvas

    /// Permitted canvas edge, in points. Below 16 the safe box stops being
    /// meaningful; above 10000 the working bitmap gets absurd.
    static let canvasRange = 16...10_000

    var canvasWidth = 500
    var canvasHeight = 500

    /// Width ÷ height, captured when the user locked the ratio. `nil` means the
    /// two dimensions move independently.
    ///
    /// Stored rather than recomputed on each edit: recomputing would take the
    /// ratio from the value that was just typed, so the lock could never hold
    /// anything — every edit would redefine what it was locking.
    private(set) var lockedAspectRatio: Double?

    var isAspectLocked: Bool { lockedAspectRatio != nil }

    /// Output at 1×, 2×… for retina assets. Multiplies the canvas *and* the
    /// padding *and* the per-image nudges, so the composition is identical at
    /// every size.
    var scaleMultiplier = 1

    /// How much this canvas has already been shrunk away from the size the user
    /// typed. 1 for the real rules; `thumbnailRules` sets it to the factor it
    /// applied.
    ///
    /// It exists because `ItemOverride`'s nudges are in **absolute canvas
    /// pixels**, so unlike padding they cannot simply be carried along inside a
    /// smaller `CanvasSettings` — they have to be converted at the point of use,
    /// and only this value knows by how much. Without it a 100px nudge stayed
    /// 100px on a 200px thumbnail of a 500px canvas, which put the artwork at
    /// the far edge of a grid tile while the written file had it at 0.70 across.
    private(set) var canvasScale: Double = 1

    /// The output multiplier of the file a thumbnail stands for. 1 in the real rules,
    /// whose canvas already includes it. See `ownSizeScale`.
    private(set) var fileMultiplier = 1

    /// Whether these are rules for the grid rather than for a file.
    private(set) var isThumbnail = false

    // MARK: Placement

    var padding = EdgeInsetsPx(uniform: 40)
    var alignment: CanvasAlignment = .center

    /// Enlarge artwork that is smaller than the safe box. On for this workflow:
    /// a logo supplied at 80px still has to fill its tile on the wall.
    var allowUpscale = true

    // MARK: Source handling

    /// Strip the whitespace the source file already carries, so that a logo
    /// exported tight and a logo exported with 15% padding end up the same
    /// visual size. Without this the tool reproduces the problem it exists to fix.
    var trimWhitespace = true
    var trimMode: ContentBounds.TrimMode = .auto
    var trimTolerance = 0.02

    // MARK: Output

    var background: CanvasBackground = .transparent
    var outputDirectoryURL: URL? = nil

    // MARK: Canvas editing

    /// Set the width, carrying the height with it while the ratio is locked.
    ///
    /// Goes through a method rather than `didSet` because the two dimensions have
    /// to be able to move each other: a `didSet` pair would recurse.
    mutating func setCanvasWidth(_ width: Int) {
        canvasWidth = Self.clampedEdge(width)
        guard let ratio = lockedAspectRatio, ratio > 0 else { return }
        canvasHeight = Self.clampedEdge(Int((Double(canvasWidth) / ratio).rounded()))
    }

    /// Set the height, carrying the width with it while the ratio is locked.
    mutating func setCanvasHeight(_ height: Int) {
        canvasHeight = Self.clampedEdge(height)
        guard let ratio = lockedAspectRatio, ratio > 0 else { return }
        canvasWidth = Self.clampedEdge(Int((Double(canvasHeight) * ratio).rounded()))
    }

    /// Turn the ratio lock on (capturing the current proportions) or off.
    mutating func setAspectLocked(_ locked: Bool) {
        guard locked, canvasHeight > 0 else {
            lockedAspectRatio = nil
            return
        }
        lockedAspectRatio = Double(canvasWidth) / Double(canvasHeight)
    }

    static func clampedEdge(_ value: Int) -> Int {
        min(max(value, canvasRange.lowerBound), canvasRange.upperBound)
    }

    // MARK: Thumbnails

    /// These same rules, shrunk so the longest canvas edge is `maxSide`.
    ///
    /// The composition is entirely proportional — padding drives the scale,
    /// alignment drives the position — so a small canvas shows the *same*
    /// picture. That is what makes the grid affordable: composing thirty
    /// 1600×1600 canvases in order to draw them at 100pt would decode hundreds
    /// of megabytes to throw almost all of it away.
    ///
    /// `scaleMultiplier` is dropped rather than scaled: it exists to make retina
    /// output files, and a thumbnail is neither.
    func thumbnailRules(maxSide: Int) -> CanvasSettings {
        var rules = self
        rules.scaleMultiplier = 1
        rules.fileMultiplier = max(1, scaleMultiplier)
        rules.isThumbnail = true

        let longest = max(canvasWidth, canvasHeight)
        guard longest > maxSide, longest > 0, maxSide > 0 else { return rules }

        let factor = Double(maxSide) / Double(longest)
        rules.canvasScale = factor
        rules.canvasWidth = max(1, Int((Double(canvasWidth) * factor).rounded()))
        rules.canvasHeight = max(1, Int((Double(canvasHeight) * factor).rounded()))
        rules.padding = EdgeInsetsPx(
            top: max(0, Int((Double(padding.top) * factor).rounded())),
            left: max(0, Int((Double(padding.left) * factor).rounded())),
            bottom: max(0, Int((Double(padding.bottom) * factor).rounded())),
            right: max(0, Int((Double(padding.right) * factor).rounded()))
        )
        return rules
    }

    // MARK: Derived

    /// The scale at which artwork has the size it has in the source, which is as large
    /// as it gets when it is not to be enlarged.
    ///
    /// Not simply 1. A large source is decoded to fewer pixels than it has, so its
    /// artwork came out smaller than it is. And a thumbnail has a smaller canvas and
    /// never the output multiplier, so a small logo filled a tile of the grid and was a
    /// speck in the file.
    ///
    /// - Parameters: the longest side of the source, and of what it was decoded to.
    func ownSizeScale(sourceSide: Int, decodedSide: Int) -> Double {
        guard decodedSide > 0 else { return 1 }
        return canvasScale / Double(fileMultiplier) * Double(sourceSide) / Double(decodedSide)
    }

    /// Actual output dimensions in pixels.
    var outputSize: CGSize {
        CGSize(
            width: max(1, canvasWidth * max(1, scaleMultiplier)),
            height: max(1, canvasHeight * max(1, scaleMultiplier))
        )
    }

    /// Padding scaled to match `outputSize`, so 40px at 1× is 80px at 2× and the
    /// two files are the same picture.
    var outputPadding: EdgeInsetsPx {
        let m = max(1, scaleMultiplier)
        return EdgeInsetsPx(
            top: padding.top * m,
            left: padding.left * m,
            bottom: padding.bottom * m,
            right: padding.right * m
        )
    }

    /// One image's override, with its nudges converted to match `outputSize`.
    ///
    /// **Anything placing artwork must go through this rather than passing a raw
    /// `ItemOverride`.** `outputSize` and `outputPadding` are already scaled, so
    /// an unconverted nudge is measured against the wrong canvas — it stayed
    /// literal while everything around it moved. That produced two visible
    /// wrongs at once: grid tiles that disagreed with the file they claim to
    /// preview, and a 2× export whose artwork sat somewhere the 1× export did
    /// not. The grid one is the worse of the two, because judging evenness
    /// across a set is the entire reason the grid exists.
    ///
    /// `scale` is deliberately untouched: it is a ratio, so it already means the
    /// same thing at any canvas size.
    func outputOverride(_ override: ItemOverride) -> ItemOverride {
        let factor = canvasScale * Double(max(1, scaleMultiplier))
        guard factor != 1 else { return override }

        var converted = override
        converted.offsetX = override.offsetX.map { $0 * factor }
        converted.offsetY = override.offsetY.map { $0 * factor }
        return converted
    }
}
