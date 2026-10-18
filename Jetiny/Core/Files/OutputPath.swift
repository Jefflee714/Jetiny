import Foundation

/// Decides where a produced file is written.
///
/// **This is the implementation of the app's first principle: a user's original
/// file is never damaged.** Output always gets a `_jetiny` suffix, so the
/// produced path can never equal the source path, and a name already taken is
/// answered with a numbered variant rather than an overwrite.
///
/// It lives in `Core` because every module that writes a file needs exactly this
/// guarantee, and a second copy of it would be free to drift from the first —
/// where "drift" means someone's photograph is silently replaced. There is one
/// implementation on purpose. Adding a suffix or a collision policy is a change
/// to a safety mechanism, not a naming preference: read
/// `docs/known-issues.md` before touching it.
enum OutputPath {

    /// Serialises path generation so two concurrent workers cannot both see the
    /// same name as free and then both write it.
    private static let lock = NSLock()

    /// Suffix appended to every produced file. Never empty — an empty suffix
    /// would let the output path equal the source path.
    private static let suffix = "_jetiny"

    /// Upper bound on collision retries, so a directory in a strange state
    /// cannot spin here forever.
    private static let maxAttempts = 9_999

    /// A writable path for the result of processing `sourceURL`.
    ///
    /// - Parameter outputDirectory: `nil` writes beside the source.
    static func forSource(_ sourceURL: URL, format: String, outputDirectory: URL?) -> URL {
        lock.lock()
        defer { lock.unlock() }

        let dir = outputDirectory ?? sourceURL.deletingLastPathComponent()
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        var candidate = dir.appendingPathComponent("\(baseName)\(suffix).\(format)")

        let fm = FileManager.default
        var counter = 1
        while fm.fileExists(atPath: candidate.path) && counter <= maxAttempts {
            candidate = dir.appendingPathComponent("\(baseName)\(suffix)_\(counter).\(format)")
            counter += 1
        }

        return candidate
    }
}
