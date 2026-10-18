import Foundation
import ImageIO
import UniformTypeIdentifiers

struct FileService {
    static let supportedImageTypes: Set<UTType> = {
        var types: Set<UTType> = [.png, .jpeg, .gif, .tiff, .bmp, .heic, .heif, .webP, .rawImage]
        // Newer formats with no `UTType` constant on macOS 14. Listed only when this
        // Mac's ImageIO can decode them — otherwise a file would be accepted here and
        // then fail at processing time, which reads as a bug rather than as "this
        // system cannot open AVIF".
        let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        for identifier in ["public.avif", "public.jpeg-xl"] where readable.contains(identifier) {
            if let type = UTType(identifier) { types.insert(type) }
        }
        return types
    }()

    static let supportedVideoTypes: Set<UTType> = [
        .mpeg4Movie, .quickTimeMovie, .movie, .avi
    ]

    /// All supported UTTypes for file pickers and drop validation
    static var allSupportedTypes: [UTType] {
        Array(supportedImageTypes) + Array(supportedVideoTypes)
    }

    // MARK: - File Discovery

    /// Discover media files from a list of URLs (files or directories).
    ///
    /// The walk itself lives in `FileDiscovery`; what stays here is the only part
    /// that is actually specific to this module — which files count, and what an
    /// item is.
    static func discoverFiles(at urls: [URL]) -> [MediaItem] {
        FileDiscovery.discover(at: urls) { url in
            isMediaFile(url) ? MediaItem(url: url) : nil
        }
    }

    /// Check if a URL points to a supported media file
    static func isMediaFile(_ url: URL) -> Bool {
        guard let utType = UTType(filenameExtension: url.pathExtension) else { return false }
        return supportedImageTypes.contains(where: { utType.conforms(to: $0) })
            || supportedVideoTypes.contains(where: { utType.conforms(to: $0) })
    }

    // MARK: - Temp Files

    /// Temporary directory for atomic writes
    static var tempDirectory: URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("Jetiny", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        return tempDir
    }

    /// Clean up temp files from previous sessions
    static func cleanupTempFiles() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("Jetiny", isDirectory: true)
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Cloud Files

    /// Check if a file is an iCloud placeholder that hasn't been downloaded
    static func isCloudFileNotDownloaded(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ]) else { return false }
        guard values.isUbiquitousItem == true else { return false }
        guard let status = values.ubiquitousItemDownloadingStatus else { return false }
        return status != URLUbiquitousItemDownloadingStatus.current
    }

    // MARK: - Disk Space

    /// Check available disk space at the given URL
    static func availableDiskSpace(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: - Permissions

    /// Check if a directory is writable
    static func isWritable(_ url: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: url.path)
    }
}
