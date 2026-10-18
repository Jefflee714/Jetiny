import CoreGraphics

// MARK: - Coordinate convention
//
// Everything in this module works in **pixels with the origin at the top-left
// and y growing downwards** — the way the user describes the problem ("40px from
// the top") and the way SwiftUI lays views out.
//
// Core Graphics contexts use a bottom-left origin. That conversion happens
// exactly once, in the renderer, and nowhere else. Doing it in more than one
// place is how images come out vertically flipped in a way nobody notices until
// a logo with text lands upside down on a client's wall.

/// Padding in pixels, named by **visual** direction.
///
/// Deliberately not `leading`/`trailing`: those flip in right-to-left layouts,
/// and "40px on the left" must mean the visual left. Same reasoning as the
/// watermark anchors — see `docs/known-issues.md`.
struct EdgeInsetsPx: Sendable, Equatable {
    var top: Int
    var left: Int
    var bottom: Int
    var right: Int

    init(top: Int, left: Int, bottom: Int, right: Int) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    init(uniform: Int) {
        self.init(top: uniform, left: uniform, bottom: uniform, right: uniform)
    }

    var horizontal: Int { left + right }
    var vertical: Int { top + bottom }

    static let zero = EdgeInsetsPx(uniform: 0)
}

/// Where the content sits inside the safe box.
///
/// A nine-position grid rather than two independent "center horizontally /
/// center vertically" flags: the flags cannot express "top-left", and every
/// combination of them is already a case here.
enum CanvasAlignment: String, Sendable, CaseIterable {
    case topLeft, top, topRight
    case left, center, right
    case bottomLeft, bottom, bottomRight

    /// 0 = flush left, 0.5 = centred, 1 = flush right.
    var horizontalFraction: Double {
        switch self {
        case .topLeft, .left, .bottomLeft:    0.0
        case .top, .center, .bottom:          0.5
        case .topRight, .right, .bottomRight: 1.0
        }
    }

    /// 0 = flush top, 0.5 = centred, 1 = flush bottom.
    var verticalFraction: Double {
        switch self {
        case .topLeft, .top, .topRight:       0.0
        case .left, .center, .right:          0.5
        case .bottomLeft, .bottom, .bottomRight: 1.0
        }
    }

    var isHorizontallyCentred: Bool { horizontalFraction == 0.5 }
    var isVerticallyCentred: Bool { verticalFraction == 0.5 }
}

/// The whitespace actually left on each side, in pixels.
///
/// This is a **result, not an input**. Four independently settable margins would
/// over-determine the problem: on a fixed canvas, `left + width + right` is
/// already the canvas width, so pinning both left and right pins the width — and
/// pinning all four pins the aspect ratio too, which no arbitrary logo will
/// match. Padding drives the scale; alignment and offsets drive the position;
/// these four numbers are what falls out.
struct EdgeMargins: Sendable, Equatable {
    let top: Double
    let left: Double
    let bottom: Double
    let right: Double
}
