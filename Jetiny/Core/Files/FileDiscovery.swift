import Foundation

/// Walks files and directories, turning what it finds into a module's own item type.
///
/// `FileImporter` used to document discovery as something that deliberately stayed
/// in the modules: which files are accepted and how an item is built is
/// module-specific, and unifying it "would need a generic protocol for no real
/// gain". The first half is still true — that part is the `make` closure. The
/// second half was wrong twice over: no protocol is needed, and with only two
/// modules the two copies of the *walk* were already identical line for line,
/// down to the 5000 limit, the `.DS_Store` check and the symlink guard. A third
/// module would have been a third copy of a scan that touches every file in the
/// user's directory tree.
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
