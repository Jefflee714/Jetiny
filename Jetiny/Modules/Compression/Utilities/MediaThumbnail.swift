import AppKit

enum MediaThumbnail {
    /// A small copy to show on screen, or `nil` when the file cannot be opened.
    static func load(from url: URL, maxPixelSize: Int) async -> CGImage? {
        if url.isSVG {
            return try? await SVGRenderer.shared.draw(url, at: [.box(maxPixelSize)]).first
        }
        return CGImage.thumbnail(from: url, maxPixelSize: maxPixelSize)
    }

    // MARK: - File list

    /// Copies already made for the list, about 45 KB each.
    ///
    /// Kept by item rather than by file: adding a file again after editing it makes
    /// a new item, which gets a new copy.
    @MainActor private static let listCopies: NSCache<NSUUID, NSImage> = {
        let copies = NSCache<NSUUID, NSImage>()
        copies.countLimit = 1_000
        return copies
    }()

    /// The copy for the list, if it has been made before.
    @MainActor static func keptListCopy(of item: MediaItem) -> NSImage? {
        listCopies.object(forKey: item.id as NSUUID)
    }

    /// The copy for the list, read from the file only the first time.
    ///
    /// The list drops a row that scrolls out of view and starts over when it comes
    /// back, and making the copy reads the whole photo. Without keeping it, going
    /// through the list a second time costs as much as the first.
    /// A row that is gone before its turn cancels, and then nothing is read.
    @MainActor static func listCopy(of item: MediaItem) async -> NSImage? {
        if let kept = keptListCopy(of: item) { return kept }
        let url = item.url
        let work = Task.detached(priority: .low) { () -> CGImage? in
            guard !Task.isCancelled else { return nil }
            return await load(from: url, maxPixelSize: 72)
        }
        let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard let made else { return nil }
        let copy = NSImage(cgImage: made)
        listCopies.setObject(copy, forKey: item.id as NSUUID)
        return copy
    }
}
