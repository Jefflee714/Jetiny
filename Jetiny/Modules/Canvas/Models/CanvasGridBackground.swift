import SwiftUI

/// What the result grid sits on.
///
/// Not cosmetic. A cut-out logo on white looks perfect right up until it goes on
/// something dark and the leftover white fringe on its antialiased edges shows up.
/// Being able to flip the backdrop is how that gets seen before exporting.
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
