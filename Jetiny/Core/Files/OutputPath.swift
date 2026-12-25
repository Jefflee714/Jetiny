import Foundation

/// Decides where a produced file is written.
///
/// **This is the implementation of the app's first principle: a user's original
/// file is never damaged.** The name handed out is never the source's own and
/// never one that is already taken — a taken name is answered with a numbered
/// variant, not with an overwrite. That holds with the `_jetiny` suffix and
/// without it; the suffix makes results easy to tell apart, it is not what keeps
/// the original safe.
///
/// It lives in `Core` because every module that writes a file needs exactly this
/// guarantee, and a second copy of it would be free to drift from the first —
/// where "drift" means someone's photograph is silently replaced. There is one
/// implementation on purpose. Changing the numbering or the collision policy is a
/// change to a safety mechanism, not a naming preference.
enum OutputPath {

    /// Why no name could be handed out. Carries no text — the wording lives in
    /// `OutputPath+Localized`.
    enum Failure: Error, Equatable {
        /// Every numbered variant is taken as well.
        case noFreeName
    }

    /// A name set aside for one produced file.
    ///
    /// Encoding takes a while, and until the file is in place the disk still says
    /// the name is free. The reservation covers that gap, so another conversion
    /// running at the same time is given a different name.
    ///
    /// Call `release()` once the file is in place or the attempt has failed, most
    /// simply with `defer`. It is not tied to the value's lifetime, because Swift
    /// may end that right after the last use, which would be before the file is
    /// moved. Forgetting to release costs a skipped number until the next launch,
    /// never a file.
    struct Reservation: Sendable {
        let url: URL
        fileprivate let key: String
        fileprivate let id: UUID

        func release() {
            OutputPath.release(self)
        }
    }

    /// Guards `reserved`, and keeps choosing a name and claiming it one step.
    private static let lock = NSLock()

    /// Names handed out and not yet released, each with the reservation holding it.
    private static var reserved: [String: UUID] = [:]

    private static let suffix = "_jetiny"

    /// Set aside a free name for the result of processing `sourceURL`.
    ///
    /// - Parameters:
    ///   - outputDirectory: `nil` writes beside the source.
    ///   - addsSuffix: `false` keeps the source's own name, so that only the
    ///     extension changes. Converting to the same extension then yields
    ///     `photo_1.png` next to `photo.png`.
    ///   - maxAttempts: upper bound on numbered variants, so a directory in a
    ///     strange state cannot spin here forever.
    static func reserve(
        for sourceURL: URL,
        format: String,
        outputDirectory: URL?,
        addsSuffix: Bool = true,
        maxAttempts: Int = 9_999
    ) throws -> Reservation {
        let directory = outputDirectory ?? sourceURL.deletingLastPathComponent()
        let stem = sourceURL.deletingPathExtension().lastPathComponent + (addsSuffix ? suffix : "")

        // Worked out before taking the lock; only names are compared inside it.
        let folder = comparableFolder(directory)
        let sourceKey = comparableKey(
            name: sourceURL.lastPathComponent,
            folder: comparableFolder(sourceURL.deletingLastPathComponent())
        )

        lock.lock()
        defer { lock.unlock() }

        for attempt in 0...maxAttempts {
            let name = attempt == 0 ? "\(stem).\(format)" : "\(stem)_\(attempt).\(format)"
            let url = directory.appendingPathComponent(name)
            let key = comparableKey(name: name, folder: folder)

            // The source is ruled out by name as well as by the disk check, so
            // that not being able to see it on disk can never make its name free.
            guard key != sourceKey,
                  reserved[key] == nil,
                  !FileManager.default.fileExists(atPath: url.path) else { continue }

            let id = UUID()
            reserved[key] = id
            return Reservation(url: url, key: key, id: id)
        }

        throw Failure.noFreeName
    }

    private static func release(_ reservation: Reservation) {
        lock.lock()
        defer { lock.unlock() }
        // Only its own claim: after a release the name may belong to someone else.
        if reserved[reservation.key] == reservation.id {
            reserved[reservation.key] = nil
        }
    }

    /// Two names that would be the same file on a default macOS volume give the
    /// same key: letter case and Unicode composition are ignored there, and a
    /// folder can be reached through a symlink. On a case-sensitive volume this
    /// only means an occasional unneeded number.
    private static func comparableKey(name: String, folder: String) -> String {
        folder + "/" + normalized(name)
    }

    private static func comparableFolder(_ url: URL) -> String {
        normalized(url.resolvingSymlinksInPath().path)
    }

    private static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }
}
