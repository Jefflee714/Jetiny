import Foundation

/// Why a file was left alone rather than renamed.
///
/// A skip is not an error — the file is intact and the user simply gets no change.
enum RenameSkipReason: Equatable, Sendable {
    case searchTextNotFound
    /// The name has fewer characters than the position being counted to.
    case nameTooShort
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
    /// Finder hides files whose name starts with a dot, so to the user the file
    /// would be gone.
    case startsWithDot
    /// It was to trade names with another file, which could not be renamed. All
    /// files in the trade kept their names.
    case tradeFailed
    /// It stepped aside for a trade that failed and could not be put back either.
    /// The payload is the file's current name.
    case leftUnderTemporaryName(String)

    /// An error from the file system that we cannot restructure.
    /// The payload is already localized by Foundation.
    case underlying(String)
}
