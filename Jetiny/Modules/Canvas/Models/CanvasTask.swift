import Foundation
import CoreGraphics

/// What one finished placement produced, in the form the UI needs.
///
/// Deliberately not `CanvasRenderer.Output`: that type carries a `CGImage`-shaped
/// view of the world and belongs to the renderer. This one is a plain value that
/// can sit in an observable status and be compared.
struct CanvasResult: Sendable, Equatable {
    let outputURL: URL
    let byteSize: Int64

    /// Total scale applied. Greater than 1 means the source was enlarged.
    let scale: Double

    /// The whitespace that ended up on each side, in output pixels.
    let margins: EdgeMargins

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }

    /// Enlarged past the point where a raster logo starts to look soft.
    var isHeavilyUpscaled: Bool { scale > 2.0 }
}

enum CanvasTaskStatus: Equatable, Sendable {
    case pending
    case working
    case done(result: CanvasResult)
    case failed(reason: CanvasFailure)
    case cancelled

    var isPending: Bool { self == .pending }
    var isWorking: Bool { self == .working }

    var isDone: Bool {
        if case .done = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Per-file state for one batch, in the order the user added the files.
///
/// A reference type so the runner can update one file's status without the whole
/// array being rewritten — the same shape the other batch in this app uses.
@Observable
@MainActor
final class CanvasTask: Identifiable {
    let id: UUID
    let item: CanvasItem
    var status: CanvasTaskStatus = .pending

    init(item: CanvasItem) {
        self.id = item.id
        self.item = item
    }

    var result: CanvasResult? {
        if case .done(let result) = status { return result }
        return nil
    }

    var failure: CanvasFailure? {
        if case .failed(let reason) = status { return reason }
        return nil
    }

    /// Translated message for display. Translation happens here, not in the
    /// services — a service that builds its own wording cannot be asserted on and
    /// ends up showing one language to users of another.
    var errorMessage: String? { failure?.userMessage }
}
