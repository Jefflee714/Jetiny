import Foundation

/// One font file in the list.
struct TypefaceItem: Identifiable, Hashable, Sendable {
    let id = UUID()
    let url: URL
    let fileSize: Int64

    var fileName: String { url.lastPathComponent }

    static let supportedExtensions: Set<String> = ["ttf", "otf", "woff", "woff2"]

    /// Several fonts in one file. Recognised only to be able to say why they are
    /// not taken.
    static let collectionExtensions: Set<String> = ["ttc", "otc"]

    init?(url: URL) {
        guard Self.supportedExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        self.url = url
        fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
