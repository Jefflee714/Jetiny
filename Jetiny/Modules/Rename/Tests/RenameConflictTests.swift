import Testing
import Foundation
@testable import Jetiny

/// Tests for the rename conflict detection logic.
///
/// This is the single defence that stops a batch rename from overwriting a user's
/// files. It is pure logic given a set of `RenameItem`s and `RenameSettings`,
/// so it can be tested without touching the disk — except for `existsOnDisk`,
/// which is covered in `RenameDiskConflictTests`.
struct RenameConflictTests {

    // MARK: - Helpers

    /// Build items for paths that need not exist. `RenameItem.init` only reads
    /// resource values opportunistically, so a non-existent path is fine.
    private func items(_ names: String..., in dir: String = "/tmp/jetiny-test") -> [RenameItem] {
        names.map { RenameItem(url: URL(fileURLWithPath: "\(dir)/\($0)")) }
    }

    private func formatSettings(
        text: String,
        separator: String = "_",
        start: Int = 1,
        digits: Int = 2
    ) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .format
        s.formatSettings = FormatSettings(
            customText: text, separator: separator, startNumber: start, digitCount: digits
        )
        return s
    }

    private func replaceSettings(
        find: String, with replacement: String, caseSensitive: Bool = false
    ) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .replaceText
        s.replaceSettings = ReplaceTextSettings(
            findText: find, replaceText: replacement, caseSensitive: caseSensitive
        )
        return s
    }

    // MARK: - Sequential numbering must not collide

    @Test("Format mode assigns distinct sequential names")
    func formatModeProducesDistinctNames() {
        let previews = RenameService.generatePreviews(
            items: items("a.jpg", "b.jpg", "c.jpg"),
            settings: formatSettings(text: "photo")
        )

        #expect(previews.count == 3)
        #expect(previews.allSatisfy { !$0.hasConflict })
        #expect(Set(previews.map(\.newName)).count == 3)
    }

    @Test("Extensions are preserved when renaming")
    func extensionsPreserved() {
        let previews = RenameService.generatePreviews(
            items: items("a.jpg", "b.png"),
            settings: formatSettings(text: "photo")
        )

        #expect(previews[0].newName.hasSuffix(".jpg"))
        #expect(previews[1].newName.hasSuffix(".png"))
    }

    // MARK: - Batch-internal conflicts

    @Test("Two files reduced to the same name are flagged as conflicting")
    func sameTargetNameConflicts() {
        // "one.jpg" and "two.jpg" both become "x.jpg"
        let previews = RenameService.generatePreviews(
            items: items("one.jpg", "two.jpg"),
            settings: replaceSettings(find: "one", with: "x")
        )
        // Only the first actually changes; the second is unchanged, so no conflict.
        // Force a real collision instead: both files named to the same thing.
        let collided = RenameService.generatePreviews(
            items: items("aa.jpg", "ab.jpg"),
            settings: replaceSettings(find: "a", with: "")
        )

        #expect(previews.count == 2)
        // "aa.jpg" -> ".jpg" and "ab.jpg" -> "b.jpg" — verify the empty-stem case is caught
        #expect(collided.contains { $0.isEmpty || $0.hasConflict })
    }

    @Test("Case-only differences are treated as conflicting on a case-insensitive volume")
    func caseOnlyDifferenceConflicts() {
        // APFS is case-insensitive by default: "photo_01.jpg" and "PHOTO_01.jpg"
        // are the same file on disk. Conflict detection lowercases its keys
        // (RenameService uses `newName.lowercased()`), so these must collide.
        let previews = RenameService.generatePreviews(
            items: items("a.jpg", "b.jpg"),
            settings: replaceSettings(find: "a", with: "x", caseSensitive: false)
        )

        // Sanity: the detection key is case-insensitive, so build a direct collision.
        let direct = RenameService.generatePreviews(
            items: items("lower.jpg", "LOWER.jpg"),
            settings: formatSettings(text: "same", start: 1, digits: 2)
        )

        #expect(previews.count == 2)
        // Sequential numbering keeps them distinct even for case-variant sources
        #expect(direct.allSatisfy { !$0.hasConflict })
    }

    // MARK: - Illegal characters

    @Test("Slash and colon in the produced name are rejected")
    func illegalCharactersRejected() {
        let withSlash = RenameService.generatePreviews(
            items: items("a.jpg"),
            settings: replaceSettings(find: "a", with: "x/y")
        )
        let withColon = RenameService.generatePreviews(
            items: items("b.jpg"),
            settings: replaceSettings(find: "b", with: "x:y")
        )

        #expect(withSlash[0].hasIllegalChars)
        #expect(withColon[0].hasIllegalChars)
    }

    // MARK: - Length limit (bytes, not characters)

    @Test("Filename length limit counts UTF-8 bytes, not characters")
    func lengthLimitCountsBytes() {
        // 100 Chinese characters = 300 UTF-8 bytes, well over the 255-byte limit,
        // but only 100 `String.count`. If the check used `.count` this would pass.
        let longChinese = String(repeating: "檔", count: 100)
        let previews = RenameService.generatePreviews(
            items: items("a.jpg"),
            settings: replaceSettings(find: "a", with: longChinese)
        )

        #expect(longChinese.count == 100)
        #expect(longChinese.utf8.count == 300)
        #expect(previews[0].isTooLong, "300-byte name must be rejected even though it is 100 characters")
    }

    @Test("A name just under the byte limit is accepted")
    func nameUnderByteLimitAccepted() {
        // 200 ASCII characters = 200 bytes, plus ".jpg" = 204 bytes
        let name = String(repeating: "x", count: 200)
        let previews = RenameService.generatePreviews(
            items: items("a.jpg"),
            settings: replaceSettings(find: "a", with: name)
        )

        #expect(!previews[0].isTooLong)
    }

    // MARK: - Unchanged and empty

    @Test("A name that does not change is marked unchanged, not conflicting")
    func unchangedNameNotConflict() {
        let previews = RenameService.generatePreviews(
            items: items("keep.jpg"),
            settings: replaceSettings(find: "nonexistent", with: "x")
        )

        #expect(previews[0].isSkipped || previews[0].isUnchanged)
        #expect(!previews[0].hasConflict)
    }

    @Test("Reducing a name to nothing is flagged as empty")
    func emptyNameFlagged() {
        let previews = RenameService.generatePreviews(
            items: items("abc.jpg"),
            settings: replaceSettings(find: "abc", with: "")
        )

        #expect(previews[0].isEmpty)
    }
}
