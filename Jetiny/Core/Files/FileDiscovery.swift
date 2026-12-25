import Foundation

/// Walks files and directories, turning what it finds into a module's own item type.
///
/// Which files are accepted and how an item is built is module-specific; that part
/// is the `make` closure. The walk itself — the 5000 limit, the `.DS_Store` check,
/// the symlink guard — is the same for every module, so it lives here once.
enum FileDiscovery {

    /// Upper bound on one scan, so that dropping a home directory on the app does
    /// not build an unbounded array.
    static let defaultLimit = 5_000

    /// Discover items under `urls`, which may be files or directories.
    ///
    /// `make` decides both acceptance and construction — return `nil` to reject a
    /// file. Directories are walked recursively, skipping hidden entries and the
    /// insides of packages.
    static func discover<T>(
        at urls: [URL],
        limit: Int = defaultLimit,
        make: (URL) -> T?
    ) -> [T] {
        var items: [T] = []
        let fm = FileManager.default

        for url in urls {
            guard items.count < limit else { break }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                let remaining = limit - items.count
                items.append(contentsOf: walk(url, limit: remaining, make: make))
            } else if let item = make(url) {
                items.append(item)
            }
        }
        return items
    }

    private static func walk<T>(_ directoryURL: URL, limit: Int, make: (URL) -> T?) -> [T] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var items: [T] = []
        for case let fileURL as URL in enumerator {
            guard items.count < limit else { break }

            // Skip system files
            let name = fileURL.lastPathComponent
            if name.hasPrefix(".") || name == ".DS_Store" { continue }

            // Check it is a regular file (not a symlink to a missing target, etc.)
            guard let resourceValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                  resourceValues.isRegularFile == true else { continue }

            if let item = make(fileURL) {
                items.append(item)
            }
        }
        return items
    }
}
