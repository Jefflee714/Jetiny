import CoreGraphics
import Testing
@testable import Jetiny

/// Tests for the canvas-dimension editing rules.
///
/// The ratio lock is the part worth pinning: it has to let each dimension drive
/// the other without the two chasing each other, and it has to keep holding the
/// proportions it was given rather than re-reading them from whatever was just
/// typed. Both are invisible in the UI until they are wrong.
struct CanvasSettingsTests {

    // MARK: - Clamping

    @Test func edgeIsClampedToTheAllowedRange() {
        #expect(CanvasSettings.clampedEdge(0) == CanvasSettings.canvasRange.lowerBound)
        #expect(CanvasSettings.clampedEdge(-100) == CanvasSettings.canvasRange.lowerBound)
        #expect(CanvasSettings.clampedEdge(999_999) == CanvasSettings.canvasRange.upperBound)
        #expect(CanvasSettings.clampedEdge(500) == 500)
    }

    @Test func settersClampInsteadOfStoringNonsense() {
        var settings = CanvasSettings()

        settings.setCanvasWidth(1)
        #expect(settings.canvasWidth == CanvasSettings.canvasRange.lowerBound)

        settings.setCanvasHeight(50_000)
        #expect(settings.canvasHeight == CanvasSettings.canvasRange.upperBound)
    }

    // MARK: - Unlocked

    @Test func dimensionsMoveIndependentlyWhenUnlocked() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_600)

        #expect(settings.canvasWidth == 1_600)
        #expect(settings.canvasHeight == 500, "height must not follow while unlocked")
    }

    // MARK: - Locked

    @Test func lockCapturesTheCurrentProportions() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_600)
        settings.setCanvasHeight(900)
        settings.setAspectLocked(true)

        #expect(settings.isAspectLocked)
        #expect(settings.lockedAspectRatio == 1_600.0 / 900.0)
    }

    @Test func widthCarriesHeightWhileLocked() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_000)
        settings.setCanvasHeight(500)
        settings.setAspectLocked(true)   // 2:1

        settings.setCanvasWidth(800)

        #expect(settings.canvasWidth == 800)
        #expect(settings.canvasHeight == 400)
    }

    @Test func heightCarriesWidthWhileLocked() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_000)
        settings.setCanvasHeight(500)
        settings.setAspectLocked(true)   // 2:1

        settings.setCanvasHeight(300)

        #expect(settings.canvasHeight == 300)
        #expect(settings.canvasWidth == 600)
    }

    /// The lock must not redefine itself from the value being typed — otherwise
    /// each edit would re-capture the ratio and the lock would hold nothing.
    @Test func ratioSurvivesRepeatedEdits() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_600)
        settings.setCanvasHeight(900)
        settings.setAspectLocked(true)

        for width in [1_200, 800, 400, 1_600] {
            settings.setCanvasWidth(width)
        }

        #expect(settings.canvasWidth == 1_600)
        #expect(settings.canvasHeight == 900, "the 16:9 it started with must still hold")
    }

    @Test func unlockingLetsDimensionsSeparateAgain() {
        var settings = CanvasSettings()
        settings.setAspectLocked(true)
        settings.setAspectLocked(false)

        #expect(!settings.isAspectLocked)
        #expect(settings.lockedAspectRatio == nil)

        settings.setCanvasWidth(1_600)
        #expect(settings.canvasHeight == 500)
    }

    /// Clamping the carried dimension must not silently break the lock's promise
    /// in the *other* direction — the driven edge stops at the bound rather than
    /// wrapping or going negative.
    // MARK: - Thumbnail rules

    /// The grid is only affordable because a thumbnail is the same picture at a
    /// smaller size. If the proportions drift, the grid stops being a check on
    /// evenness and becomes a second opinion that disagrees with the output.
    @Test func thumbnailKeepsCanvasProportions() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_600)
        settings.setCanvasHeight(900)

        let thumb = settings.thumbnailRules(maxSide: 200)

        #expect(max(thumb.canvasWidth, thumb.canvasHeight) == 200)
        let sourceRatio = 1_600.0 / 900.0
        let thumbRatio = Double(thumb.canvasWidth) / Double(thumb.canvasHeight)
        #expect(abs(sourceRatio - thumbRatio) < 0.01)
    }

    @Test func thumbnailScalesPaddingWithTheCanvas() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(1_000)
        settings.setCanvasHeight(1_000)
        settings.padding = EdgeInsetsPx(uniform: 100)   // a tenth of the canvas

        let thumb = settings.thumbnailRules(maxSide: 200)

        #expect(thumb.canvasWidth == 200)
        #expect(thumb.padding.top == 20, "padding must stay a tenth of the canvas")
        #expect(thumb.padding.left == 20)
    }

    /// `scaleMultiplier` makes retina *files*. A thumbnail is not one, and
    /// carrying it through would multiply the work the grid was meant to avoid.
    @Test func thumbnailDropsTheOutputMultiplier() {
        var settings = CanvasSettings()
        settings.scaleMultiplier = 3

        let thumb = settings.thumbnailRules(maxSide: 200)

        #expect(thumb.scaleMultiplier == 1)
        #expect(Int(thumb.outputSize.width) <= 200)
    }

    @Test func thumbnailLeavesAnAlreadySmallCanvasAlone() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(120)
        settings.setCanvasHeight(80)
        settings.padding = EdgeInsetsPx(uniform: 10)

        let thumb = settings.thumbnailRules(maxSide: 200)

        #expect(thumb.canvasWidth == 120)
        #expect(thumb.canvasHeight == 80)
        #expect(thumb.padding.top == 10)
    }

    // MARK: - Per-image nudges across canvas sizes

    /// The nudges are absolute canvas pixels, so unlike padding they do not
    /// survive being carried inside a smaller `CanvasSettings` — they have to be
    /// converted. Untouched, a 100px nudge stayed 100px on a 200px thumbnail of
    /// a 500px canvas, which is half the tile.
    @Test func thumbnailConvertsNudgesToItsOwnScale() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(500)
        settings.setCanvasHeight(500)

        let thumb = settings.thumbnailRules(maxSide: 200)   // factor 0.4
        let nudged = thumb.outputOverride(ItemOverride(offsetX: 100, offsetY: -50))

        #expect(nudged.offsetX == 40)
        #expect(nudged.offsetY == -20)
    }

    /// `scaleMultiplier` is the same problem in the other direction: the canvas
    /// and the padding double, so a nudge that stays literal means the 2× file
    /// is not the 1× file.
    @Test func outputMultiplierConvertsNudgesToo() {
        var settings = CanvasSettings()
        settings.scaleMultiplier = 2

        let nudged = settings.outputOverride(ItemOverride(offsetX: 100))

        #expect(nudged.offsetX == 200)
    }

    /// A ratio already means the same thing at any size. Scaling it would apply
    /// the canvas factor twice.
    @Test func nudgeConversionLeavesScaleAndTrimAlone() {
        var settings = CanvasSettings()
        settings.scaleMultiplier = 3

        let source = ItemOverride(scale: 1.5, offsetX: 10, trimWhitespace: false)
        let converted = settings.outputOverride(source)

        #expect(converted.scale == 1.5)
        #expect(converted.trimWhitespace == false)
        #expect(converted.offsetX == 30)
    }

    /// Nothing to convert must stay untouched — including the distinction
    /// between "no nudge" and "a nudge of zero", which `ItemOverride` uses to
    /// mean "following the batch rules".
    @Test func nudgeConversionIsIdentityAtOneToOne() {
        let settings = CanvasSettings()
        let following = settings.outputOverride(.none)

        #expect(following.offsetX == nil)
        #expect(following.offsetY == nil)
        #expect(settings.outputOverride(ItemOverride(offsetX: 25)).offsetX == 25)
    }

    /// The property the whole fix exists for: the same nudge has to land in the
    /// same *relative* spot whether it is being written to a file at 1×, written
    /// at 2×, or drawn into a grid tile. This is what the grid promises.
    @Test func nudgedArtworkLandsAtTheSameRelativeSpotAtEverySize() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(500)
        settings.setCanvasHeight(500)
        settings.padding = EdgeInsetsPx(uniform: 40)
        settings.alignment = .center

        var twoX = settings
        twoX.scaleMultiplier = 2
        let thumb = settings.thumbnailRules(maxSide: 200)

        let nudge = ItemOverride(offsetX: 100)
        let content = CGSize(width: 100, height: 100)

        func relativeCentre(_ rules: CanvasSettings) -> Double {
            let placement = CanvasLayout.place(
                content: content,
                in: rules.outputSize,
                padding: rules.outputPadding,
                alignment: rules.alignment,
                allowUpscale: rules.allowUpscale,
                override: rules.outputOverride(nudge)
            )
            return placement.rect.midX / rules.outputSize.width
        }

        let base = relativeCentre(settings)
        #expect(abs(relativeCentre(twoX) - base) < 0.0001, "a 2× export must be the same picture")
        #expect(abs(relativeCentre(thumb) - base) < 0.0001, "a grid tile must not disagree with the file")
    }

    @Test func carriedDimensionStaysInRange() {
        var settings = CanvasSettings()
        settings.setCanvasWidth(10_000)
        settings.setCanvasHeight(16)
        settings.setAspectLocked(true)   // extremely wide

        settings.setCanvasWidth(10_000)

        #expect(CanvasSettings.canvasRange.contains(settings.canvasWidth))
        #expect(CanvasSettings.canvasRange.contains(settings.canvasHeight))
    }
}
