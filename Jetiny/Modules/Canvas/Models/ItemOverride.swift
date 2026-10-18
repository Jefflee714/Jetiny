import Foundation

/// One image's departure from the batch rules.
///
/// Every field is optional and `nil` means "follow the global settings", so an
/// untouched item carries no state at all and automatically picks up any later
/// change to the batch rules.
///
/// This type is why direct manipulation can be added later without redesigning
/// anything: dragging an image on a canvas, or resizing it with a handle, is
/// just a write into `offsetX`/`offsetY`/`scale`. The layout maths already reads
/// them, so a mouse-driven editor is additive rather than a rewrite.
struct ItemOverride: Sendable, Equatable {

    /// Multiplier on top of the scale the rules produced. `1.0` changes nothing.
    var scale: Double?

    /// Horizontal nudge in pixels, positive to the right.
    var offsetX: Double?

    /// Vertical nudge in pixels, positive downwards.
    var offsetY: Double?

    /// Override the global "trim existing whitespace" decision for this one
    /// image — some brand guidelines mandate the padding built into the file.
    var trimWhitespace: Bool?

    static let none = ItemOverride()

    /// Whether the user has touched this item, for flagging it in the list.
    var isModified: Bool {
        scale != nil || offsetX != nil || offsetY != nil || trimWhitespace != nil
    }

    /// Drop every override, returning the item to the batch rules.
    mutating func clear() { self = .none }
}
