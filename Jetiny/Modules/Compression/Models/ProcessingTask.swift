import Foundation

enum ProcessingStatus: Equatable, Sendable {
    case pending
    case processing(progress: Double)
    case completed(result: ProcessingResult)
    case failed(reason: ProcessingFailure)
    case cancelled

    var isCompleted: Bool {
        switch self {
        case .completed: return true
        default: return false
        }
    }

    var isFailed: Bool {
        switch self {
        case .failed: return true
        default: return false
        }
    }

    var isPending: Bool {
        switch self {
        case .pending: return true
        default: return false
        }
    }

    var isProcessing: Bool {
        switch self {
        case .processing: return true
        default: return false
        }
    }
}

@Observable
@MainActor
final class ProcessingTask: Identifiable {
    let id: UUID = UUID()
    let mediaItem: MediaItem
    var status: ProcessingStatus = .pending

    init(mediaItem: MediaItem) {
        self.mediaItem = mediaItem
    }

    var progress: Double {
        switch status {
        case .processing(let p): return p
        case .completed: return 1.0
        default: return 0.0
        }
    }

    var result: ProcessingResult? {
        switch status {
        case .completed(let r): return r
        default: return nil
        }
    }

    /// The failure itself, for callers that need to branch on the cause.
    var failure: ProcessingFailure? {
        switch status {
        case .failed(let reason): return reason
        default: return nil
        }
    }

    /// Translated message for display. Translation happens here, not in the services.
    var errorMessage: String? {
        failure?.userMessage
    }
}
