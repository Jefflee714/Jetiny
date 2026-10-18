import Testing
import CoreGraphics
@testable import Jetiny

/// Tests for the placement maths.
///
/// Two of these — "never cropped" and "never distorted" — are the promises the
/// whole module is built on, so they are asserted directly rather than inferred
/// from looking at output. The rest pin down the behaviour at the edges, where
/// a malformed logo could otherwise push a `NaN` into a drawing call.
struct CanvasLayoutTests {

    private let canvas = CGSize(width: 500, height: 500)

    private func place(
        _ content: CGSize,
        canvas: CGSize? = nil,
        padding: Int = 40,
        alignment: CanvasAlignment = .center,
        allowUpscale: Bool = true,
        override: ItemOverride = .none
    ) -> CanvasLayout.Placement {
        CanvasLayout.place(
            content: content,
            in: canvas ?? self.canvas,
            padding: EdgeInsetsPx(uniform: padding),
            alignment: alignment,
            allowUpscale: allowUpscale,
            override: override
        )
    }

    private func isClose(_ a: Double, _ b: Double, within: Double = 0.001) -> Bool {
        abs(a - b) <= within
    }

    // MARK: - The two promises

    @Test("Content is never cropped: the frame stays inside the canvas")
    func neverCropped() {
        let shapes = [
            CGSize(width: 200, height: 100), CGSize(width: 100, height: 200),
            CGSize(width: 1000, height: 10), CGSize(width: 10, height: 1000),
            CGSize(width: 4000, height: 4000), CGSize(width: 7, height: 7)
        ]

        for shape in shapes {
            for upscale in [true, false] {
                let p = place(shape, allowUpscale: upscale)
                #expect(p.rect.minX >= -0.001, "\(shape) escaped left")
                #expect(p.rect.minY >= -0.001, "\(shape) escaped top")
                #expect(p.rect.maxX <= canvas.width + 0.001, "\(shape) escaped right")
                #expect(p.rect.maxY <= canvas.height + 0.001, "\(shape) escaped bottom")
            }
        }
    }

    @Test("Content is never distorted: the aspect ratio survives")
    func neverDistorted() {
        let shapes = [
            CGSize(width: 200, height: 100), CGSize(width: 33, height: 977),
            CGSize(width: 1000, height: 10), CGSize(width: 640, height: 640)
        ]

        for shape in shapes {
            let p = place(shape)
            let before = shape.width / shape.height
            let after = p.rect.width / p.rect.height
            #expect(isClose(before, after, within: 0.0001), "\(shape) was distorted")
        }
    }

    // MARK: - Centring

    @Test("Centred content leaves equal margins on opposite sides")
    func centringIsSymmetric() {
        let p = place(CGSize(width: 200, height: 100))

        #expect(isClose(p.margins.left, p.margins.right))
        #expect(isClose(p.margins.top, p.margins.bottom))
    }

    @Test("A wide logo touches the padding on the left and right")
    func wideContentFillsHorizontally() {
        // 200×100 in a 420×420 safe box scales by 2.1 → 420 wide, 210 tall.
        let p = place(CGSize(width: 200, height: 100))

        #expect(isClose(p.margins.left, 40))
        #expect(isClose(p.margins.right, 40))
        #expect(isClose(p.margins.top, 145))
        #expect(isClose(p.margins.bottom, 145))
    }

    @Test("Zero padding puts a matching shape flush against the canvas edge")
    func zeroPaddingIsFlush() {
        let p = place(CGSize(width: 500, height: 250), padding: 0)

        #expect(isClose(p.scale, 1))
        #expect(isClose(p.margins.left, 0))
        #expect(isClose(p.margins.right, 0))
    }

    // MARK: - Alignment

    @Test("Top-left alignment sits against the padding, not the canvas")
    func topLeftAlignment() {
        let p = place(CGSize(width: 100, height: 200), alignment: .topLeft)

        #expect(isClose(p.margins.left, 40))
        #expect(isClose(p.margins.top, 40))
    }

    @Test("Every alignment keeps the same size, only the position moves")
    func alignmentDoesNotChangeSize() {
        let reference = place(CGSize(width: 300, height: 120))

        for alignment in CanvasAlignment.allCases {
            let p = place(CGSize(width: 300, height: 120), alignment: alignment)
            #expect(isClose(p.rect.width, reference.rect.width))
            #expect(isClose(p.rect.height, reference.rect.height))
        }
    }

    // MARK: - Upscaling

    @Test("A small logo is enlarged to the safe box when upscaling is allowed")
    func upscalesWhenAllowed() {
        let p = place(CGSize(width: 42, height: 42), allowUpscale: true)

        #expect(p.scale > 1)
        #expect(isClose(p.rect.width, 420))
    }

    @Test("A small logo keeps its own size when upscaling is off")
    func doesNotUpscaleWhenDisallowed() {
        let p = place(CGSize(width: 42, height: 42), allowUpscale: false)

        #expect(isClose(p.scale, 1))
        #expect(isClose(p.rect.width, 42))
        // Still centred, just smaller than the safe box.
        #expect(isClose(p.margins.left, p.margins.right))
    }

    @Test("A logo larger than the canvas is shrunk even with upscaling off")
    func shrinksRegardlessOfUpscaleSetting() {
        let p = place(CGSize(width: 4000, height: 4000), allowUpscale: false)

        #expect(p.scale < 1)
        #expect(isClose(p.rect.width, 420))
    }

    // MARK: - Overrides

    @Test("A horizontal nudge moves the frame without resizing it")
    func offsetMovesWithoutResizing() {
        let base = place(CGSize(width: 200, height: 100))
        let moved = place(CGSize(width: 200, height: 100),
                          override: ItemOverride(offsetX: 25))

        #expect(isClose(moved.rect.width, base.rect.width))
        #expect(isClose(moved.margins.left, base.margins.left + 25))
        // What is taken from one side is given to the other.
        #expect(isClose(moved.margins.left + moved.margins.right,
                        base.margins.left + base.margins.right))
    }

    @Test("A scale override multiplies the scale the rules produced")
    func scaleOverrideMultiplies() {
        let base = place(CGSize(width: 200, height: 100))
        let bigger = place(CGSize(width: 200, height: 100),
                           override: ItemOverride(scale: 1.5))

        #expect(isClose(bigger.scale, base.scale * 1.5))
        #expect(isClose(bigger.rect.width, base.rect.width * 1.5))
    }

    @Test("An untouched override changes nothing")
    func emptyOverrideIsANoOp() {
        let plain = place(CGSize(width: 200, height: 100))
        let overridden = place(CGSize(width: 200, height: 100), override: .none)

        #expect(plain == overridden)
        #expect(!ItemOverride.none.isModified)
    }

    // MARK: - Degenerate input

    @Test("Zero-sized content produces a degenerate placement, not a crash")
    func zeroContent() {
        for shape in [CGSize(width: 0, height: 100),
                      CGSize(width: 100, height: 0),
                      CGSize(width: -5, height: 10)] {
            let p = place(shape)
            #expect(p.isDegenerate)
            #expect(p.scale == 0)
        }
    }

    @Test("Non-finite content produces a degenerate placement, not a NaN")
    func nonFiniteContent() {
        let p = place(CGSize(width: CGFloat.nan, height: 100))

        #expect(p.isDegenerate)
        #expect(p.rect.width.isFinite)
        #expect(p.scale.isFinite)
    }

    @Test("Padding wider than the canvas squeezes rather than inverting")
    func paddingLargerThanCanvas() {
        let p = place(CGSize(width: 200, height: 100), padding: 400)

        #expect(p.rect.width > 0)
        #expect(p.rect.height > 0)
        #expect(p.scale.isFinite)
        #expect(p.rect.maxX <= canvas.width + 0.001)
    }

    @Test("Extreme aspect ratios stay finite and positive")
    func extremeAspectRatios() {
        for shape in [CGSize(width: 10_000, height: 1), CGSize(width: 1, height: 10_000)] {
            let p = place(shape)
            #expect(p.rect.width > 0)
            #expect(p.rect.height > 0)
            #expect(p.scale.isFinite)
            #expect(!p.isDegenerate)
        }
    }

    // MARK: - Safe box

    @Test("Asymmetric padding produces an asymmetric safe box")
    func asymmetricPadding() {
        let box = CanvasLayout.safeBox(
            in: canvas,
            padding: EdgeInsetsPx(top: 10, left: 20, bottom: 30, right: 40)
        )

        #expect(isClose(box.minX, 20))
        #expect(isClose(box.minY, 10))
        #expect(isClose(box.width, 500 - 60))
        #expect(isClose(box.height, 500 - 40))
    }
}
