import Foundation

struct TypefaceResult: Equatable, Sendable {
    let outputURL: URL
    let byteSize: Int64
}

enum TypefaceTaskStatus: Equatable, Sendable {
    case pending
    case working
    case done(TypefaceResult)
    /// The source is in this format already; nothing was written.
    case alreadyInFormat
    case failed(TypefaceFailure)
    case cancelled
}

/// One font going to one format.
@Observable
@MainActor
final class TypefaceTask: Identifiable {
    let id = UUID()
    let item: TypefaceItem
    let format: TypefaceFormat
    var status: TypefaceTaskStatus = .pending

    /// How far along it is, 0 to 1. A large font takes long enough on its own that
    /// counting finished files would look like nothing is happening.
    var fraction = 0.0

    init(item: TypefaceItem, format: TypefaceFormat) {
        self.item = item
        self.format = format
    }

    var result: TypefaceResult? {
        if case .done(let result) = status { return result }
        return nil
    }

    var failure: TypefaceFailure? {
        if case .failed(let failure) = status { return failure }
        return nil
    }
}
