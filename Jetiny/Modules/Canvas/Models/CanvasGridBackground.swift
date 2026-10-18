import SwiftUI

/// What the result grid sits on.
///
/// Not cosmetic. A cut-out logo on white looks perfect right up until it goes on
/// a dark wall and the leftover white fringe on its antialiased edges shows up.
/// Being able to flip the backdrop is how that gets caught here rather than at
/// the printer — which is the whole reason the grid exists.
enum CanvasGridBackground: String, CaseIterable, Identifiable, Sendable {
    case checkerboard
    case white
    case black

    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .checkerboard: "方格"
        case .white:        "白底"
        case .black:        "黑底"
        }
    }

    /// The flat fill, or `nil` when the checkerboard should be drawn instead.
    var fill: Color? {
        switch self {
        case .checkerboard: nil
        case .white:        .white
        case .black:        .black
        }
    }
}
