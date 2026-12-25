import Testing
import Foundation
@testable import Jetiny

/// Tests for the artwork cache key.
///
/// A wrong key here does not crash — it serves a stale thumbnail. That reads to
/// the user as "some images randomly ignore my settings", which is about the
/// worst failure mode available: intermittent, invisible when reading the code, and it
/// undermines the one thing the grid is for (being trustworthy).
///
/// So every field is pinned in both directions: changing it must change the key,
/// and changing something it must *not* depend on must leave the key alone.
struct CanvasArtworkCacheTests {

    private func makeFile(_ name: String, bytes: Int = 64) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-canvas-cache-tests", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(repeating: 0xAB, count: bytes).write(to: url)
        return url
    }

    private func key(
        _ url: URL,
        _ settings: CanvasSettings,
        _ override: ItemOverride = .none
    ) -> CanvasArtworkCache.Key {
        CanvasArtworkCache.Key(source: url, settings: settings, override: override)
    }

    // MARK: - Must invalidate

    @Test func trimToggleChangesTheKey() throws {
        let url = try makeFile("trim.bin")
        var on = CanvasSettings();  on.trimWhitespace = true
        var off = CanvasSettings(); off.trimWhitespace = false

        #expect(key(url, on) != key(url, off))
    }

    @Test func trimModeChangesTheKey() throws {
        let url = try makeFile("mode.bin")
        var alpha = CanvasSettings();     alpha.trimMode = .alpha
        var nearWhite = CanvasSettings(); nearWhite.trimMode = .nearWhite

        #expect(key(url, alpha) != key(url, nearWhite))
    }

    @Test func trimToleranceChangesTheKey() throws {
        let url = try makeFile("tolerance.bin")
        var loose = CanvasSettings(); loose.trimTolerance = 0.02
        var tight = CanvasSettings(); tight.trimTolerance = 0.10

        #expect(key(url, loose) != key(url, tight))
    }

    /// The per-image override decides the *effective* trim. Keying on the global
    /// flag alone would collide two genuinely different results.
    @Test func perImageTrimOverrideChangesTheKey() throws {
        let url = try makeFile("override.bin")
        var settings = CanvasSettings()
        settings.trimWhitespace = true

        var keepsPadding = ItemOverride()
        keepsPadding.trimWhitespace = false

        #expect(key(url, settings) != key(url, settings, keepsPadding))
    }

    /// An override that merely restates the global value must *not* split the
    /// cache — it is the same decode.
    @Test func redundantOverrideKeepsTheSameKey() throws {
        let url = try makeFile("redundant.bin")
        var settings = CanvasSettings()
        settings.trimWhitespace = true

        var sameAsGlobal = ItemOverride()
        sameAsGlobal.trimWhitespace = true

        #expect(key(url, settings) == key(url, settings, sameAsGlobal))
    }

    @Test func differentFilesGetDifferentKeys() throws {
        let a = try makeFile("a.bin")
        let b = try makeFile("b.bin")
        let settings = CanvasSettings()

        #expect(key(a, settings) != key(b, settings))
    }

    /// Replacing a file with a different one of the same name must not keep
    /// showing the old picture — the grid would be displaying something that is
    /// no longer on disk.
    @Test func rewritingTheFileChangesTheKey() throws {
        let url = try makeFile("rewritten.bin", bytes: 64)
        let settings = CanvasSettings()
        let before = key(url, settings)

        try Data(repeating: 0x01, count: 4_096).write(to: url)
        let after = key(url, settings)

        #expect(before != after)
    }

    // MARK: - Must NOT invalidate

    /// The whole point: these are the controls the user drags, and none of them
    /// affect the decoded artwork. If any of them split the key, the cache stops
    /// helping precisely when it is needed.

    @Test func placementControlsDoNotChangeTheKey() throws {
        let url = try makeFile("placement.bin")
        let base = CanvasSettings()

        var padded = base
        padded.padding = EdgeInsetsPx(uniform: 200)

        var aligned = base
        aligned.alignment = .bottomRight

        var noUpscale = base
        noUpscale.allowUpscale = false

        var tinted = base
        tinted.background = .white

        #expect(key(url, base) == key(url, padded))
        #expect(key(url, base) == key(url, aligned))
        #expect(key(url, base) == key(url, noUpscale))
        #expect(key(url, base) == key(url, tinted))
    }

    @Test func nudgingOneImageDoesNotChangeTheKey() throws {
        let url = try makeFile("nudge.bin")
        let settings = CanvasSettings()

        var nudged = ItemOverride()
        nudged.offsetX = 40
        nudged.offsetY = -25
        nudged.scale = 1.4

        #expect(key(url, settings) == key(url, settings, nudged))
    }

    /// Thumbnail rules always normalise the canvas to the same longest edge, so
    /// the decode resolution — and therefore the key — is the same whatever the
    /// real canvas is. This is what makes dragging the size fields cheap.
    @Test func canvasSizeDoesNotChangeTheThumbnailKey() throws {
        let url = try makeFile("canvas.bin")

        var small = CanvasSettings()
        small.setCanvasWidth(500)
        small.setCanvasHeight(500)

        var large = CanvasSettings()
        large.setCanvasWidth(4_000)
        large.setCanvasHeight(2_250)
        large.scaleMultiplier = 3

        #expect(
            key(url, small.thumbnailRules(maxSide: 200))
                == key(url, large.thumbnailRules(maxSide: 200))
        )
    }

    // MARK: - Room

    /// Sixty images is what the cache is meant to hold. One that is decoded twice must
    /// not take the place of another: past the limit every drag of a slider decodes the
    /// whole grid again.
    @Test func decodingTwiceTakesNoMoreRoom() async throws {
        let cache = CanvasArtworkCache()
        let image = try #require(TestImages.make(width: 2, height: 2) { _, _ in TestImages.red })
        let first = CanvasArtwork(image: image, sourceSide: 3_000, decodedSide: 600)
        let larger = CanvasArtwork(image: image, sourceSide: 3_000, decodedSide: 1_200)
        let keys = (0..<60).map { key(URL(fileURLWithPath: "/nowhere/\($0).png"), CanvasSettings()) }

        for key in keys {
            await cache.store(first, for: key)
            await cache.store(larger, for: key, side: 1_200)
        }
        for key in keys {
            #expect(await cache.cached(key)?.decodedSide == 600)
            #expect(await cache.cached(key, side: 1_200)?.decodedSide == 1_200)
            // Another size is another picture, not close enough.
            #expect(await cache.cached(key, side: 2_400) == nil)
        }
    }
}
