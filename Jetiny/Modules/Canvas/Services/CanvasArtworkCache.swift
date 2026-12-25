import CoreGraphics
import Foundation

/// A decoded, trimmed image on its way between tasks.
///
/// `CGImage` is not `Sendable`. These are created once and only ever read
/// afterwards, which is the case `@unchecked` exists for.
struct CanvasArtwork: @unchecked Sendable {
    let image: CGImage
    /// The longest side of the source file, and of what it was decoded to before
    /// trimming. Together they say how many of its pixels are left.
    let sourceSide: Int
    let decodedSide: Int
}

/// Caches the expensive half of composing a thumbnail.
///
/// Composing splits cleanly in two: **decode the file and find its artwork**,
/// then **place that artwork on a canvas**. The first half reads from disk and
/// scans a full RGBA buffer for content bounds; the second draws one image into
/// a small bitmap and costs almost nothing.
///
/// Only the first half is cached, because only the first half is slow — and,
/// crucially, most of what the user drags does not affect it. Canvas size,
/// padding, alignment, background, upscaling and per-image nudges all change
/// *placement only*, so with this in front of them a slider drag stops re-reading
/// every file on disk.
///
/// Note that for grid thumbnails the decode size is **constant**:
/// `thumbnailRules` always scales the canvas to the same longest edge, so
/// changing the real canvas size does not invalidate anything here either.
///
/// The exception is a source that has to be decoded again, larger, because it is mostly
/// margin; see `largerSide`. The second decode shares the entry of the first. As an entry
/// of its own it halved the number of images that fit, and past that number a slider
/// drag was back to reading every file.
actor CanvasArtworkCache {
    static let shared = CanvasArtworkCache()

    /// Everything that can change the decoded, trimmed result.
    ///
    /// Getting this wrong does not crash — it shows a stale thumbnail, which
    /// reads as "some images randomly ignore my settings" and is miserable to
    /// diagnose. `CanvasArtworkCacheTests` pins each field down.
    struct Key: Hashable, Sendable {
        let path: String

        /// File identity. Without these, replacing a file in Finder with a new
        /// one of the same name would keep showing the old picture — the grid
        /// would be displaying something that is no longer on disk.
        let modified: Date?
        let byteSize: Int64

        let workingPixelSize: Int

        /// The *effective* decision, with the per-image override already folded
        /// in — storing the global flag would collide two genuinely different
        /// results under one key.
        let trims: Bool
        let trimMode: ContentBounds.TrimMode
        let trimTolerance: Double

        init(source: URL, settings: CanvasSettings, override: ItemOverride) {
            // `FileManager`, not `URL.resourceValues`: `URL` caches resource
            // values on the instance, so a file replaced on disk kept reporting
            // its old size and date — the key would not change and the grid would
            // go on showing artwork that no longer exists. Caught by
            // `rewritingTheFileChangesTheKey`, not by review.
            let attributes = try? FileManager.default.attributesOfItem(atPath: source.path)
            self.path = source.path
            self.modified = attributes?[.modificationDate] as? Date
            self.byteSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            self.workingPixelSize = CanvasRenderer.workingPixelSize(for: settings)
            self.trims = override.trimWhitespace ?? settings.trimWhitespace
            self.trimMode = settings.trimMode
            self.trimTolerance = settings.trimTolerance
        }
    }

    /// Ceiling on retained artwork. At the sizes the grid decodes (longest edge
    /// 600, so at most ~1.4 MB each) this caps the cache at roughly 85 MB, which
    /// is a deliberate number for an 8 GB target machine.
    private let limit = 60

    private struct Entry {
        let artwork: CanvasArtwork
        /// The latest larger decode, with the size that was asked for.
        var larger: (side: Int, artwork: CanvasArtwork)?
        var lastUsed: UInt64
    }

    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0

    /// - Parameter side: the size of the larger decode, when that is the one wanted.
    func cached(_ key: Key, side: Int? = nil) -> CanvasArtwork? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.lastUsed = clock
        entries[key] = entry
        guard let side else { return entry.artwork }
        return entry.larger?.side == side ? entry.larger?.artwork : nil
    }

    func store(_ artwork: CanvasArtwork, for key: Key, side: Int? = nil) {
        clock &+= 1
        if let side {
            // Gone if it was evicted in the meantime: then it is simply decoded again.
            entries[key]?.larger = (side, artwork)
            return
        }
        entries[key] = Entry(artwork: artwork, lastUsed: clock)
        evictIfNeeded()
    }

    /// Drop everything. Used when the queue is cleared — holding artwork for
    /// files the user has removed is just retained memory with no reader.
    func removeAll() {
        entries.removeAll()
    }

    private func evictIfNeeded() {
        guard entries.count > limit else { return }
        let ordered = entries.sorted { $0.value.lastUsed < $1.value.lastUsed }
        for (key, _) in ordered.prefix(entries.count - limit) {
            entries.removeValue(forKey: key)
        }
    }
}
