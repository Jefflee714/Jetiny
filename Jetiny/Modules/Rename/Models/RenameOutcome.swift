import Foundation

/// Why a file was left alone rather than renamed.
///
/// A skip is not an error — the file is intact and the user simply gets no change.
enum RenameSkipReason: Equatable, Sendable {
    case searchTextNotFound
    case emptyName
    case nameConflictInBatch
    case nameUnchanged
}

/// Why a rename could not be performed.
///
/// Like `ProcessingFailure`, this carries no human-readable text — the
/// presentation layer translates it (see `RenameOutcome+Localized`).
enum RenameFailure: Equatable, Sendable {
    /// Detected while generating previews: the target name already exists on disk.
    case targetExistsOnDisk
    /// Detected at execution time, immediately before the move.
    case targetFileExists
    case illegalCharacters
    case nameTooLong

    /// An error from the file system that we cannot restructure.
    /// The payload is already localized by Foundation.
    case underlying(String)
}
