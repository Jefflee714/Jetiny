import Testing
import Foundation
@testable import Jetiny

/// Case-only renames (`img.jpg` → `IMG.jpg`) on a case-insensitive volume.
///
/// APFS is case-insensitive by default, so `fileExists` answers "yes" for the
/// target of a case-only rename — the file it found *is* the source. Treating
/// that as a collision blocked the entire batch and told the user "the target
/// filename already exists", pointing them at a file that does not exist.
///
/// These tests touch the disk on purpose: both `existsOnDisk` and
/// `executeRenames` stat it, and the whole defect lives in what `stat` reports.
struct RenameCaseOnlyTests {

    // MARK: - Helpers

    /// A fresh temp directory holding one-byte files named `names`.
    private func makeSandbox(_ names: String...) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-case-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            FileManager.default.createFile(
                atPath: dir.appendingPathComponent(name).path, contents: Data([0x01])
            )
        }
        return dir
    }

    private func replacing(_ find: String, with replacement: String) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .replaceText
        s.replaceSettings = ReplaceTextSettings(
            findText: find, replaceText: replacement, caseSensitive: true
        )
        return s
    }

    /// Directory contents, sorted and without dot files. A stray `.DS_Store` in the
    /// temp directory must not turn these assertions red for an unrelated reason.
    private func visibleFiles(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }

    private func isSuccess(_ status: RenameResultStatus) -> Bool {
        if case .success = status { return true }
        return false
    }

    // MARK: - The case-only rename must be allowed

    @Test("A case-only rename is not reported as an existing file")
    func caseOnlyRenameIsNotACollision() throws {
        let dir = try makeSandbox("img.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previews = RenameService.generatePreviews(
            items: [RenameItem(url: dir.appendingPathComponent("img.jpg"))],
            settings: replacing("img", with: "IMG")
        )

        #expect(previews.count == 1)
        #expect(previews[0].newName == "IMG.jpg")
        #expect(!previews[0].isUnchanged, "the name differs, even if only in case")
        #expect(!previews[0].existsOnDisk, "the file it collided with is the source itself")
    }

    @Test("A case-only rename actually lands on disk")
    func caseOnlyRenameExecutes() throws {
        let dir = try makeSandbox("img.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previews = RenameService.generatePreviews(
            items: [RenameItem(url: dir.appendingPathComponent("img.jpg"))],
            settings: replacing("img", with: "IMG")
        )
        let results = RenameService.executeRenames(previews: previews)

        #expect(results.count == 1)
        #expect(isSuccess(results[0].status), "got \(String(describing: results[0].status))")
        let listed = try visibleFiles(in: dir)
        #expect(listed == ["IMG.jpg"], "APFS is case-preserving; got \(listed)")
    }

    @Test("A case change in part of a longer name is allowed too")
    func partialCaseChangeExecutes() throws {
        let dir = try makeSandbox("photo_dsc_01.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previews = RenameService.generatePreviews(
            items: [RenameItem(url: dir.appendingPathComponent("photo_dsc_01.jpg"))],
            settings: replacing("dsc", with: "DSC")
        )
        #expect(!previews[0].existsOnDisk)

        let results = RenameService.executeRenames(previews: previews)
        #expect(isSuccess(results[0].status), "got \(String(describing: results[0].status))")
        let listed = try visibleFiles(in: dir)
        #expect(listed == ["photo_DSC_01.jpg"], "got \(listed)")
    }

    @Test("Renaming back down to lower case works as well")
    func caseOnlyRenameRoundTrips() throws {
        let dir = try makeSandbox("IMG.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previews = RenameService.generatePreviews(
            items: [RenameItem(url: dir.appendingPathComponent("IMG.jpg"))],
            settings: replacing("IMG", with: "img")
        )
        let results = RenameService.executeRenames(previews: previews)

        #expect(isSuccess(results[0].status), "got \(String(describing: results[0].status))")
        let listed = try visibleFiles(in: dir)
        #expect(listed == ["img.jpg"], "got \(listed)")
    }

    // MARK: - A real collision must still block (the file-safety half)

    @Test("A target that is a genuinely different file is still flagged")
    func realCollisionStillFlagged() throws {
        let dir = try makeSandbox("a.jpg", "b.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Only a.jpg is in the batch, so the source-URL exemption does not apply.
        let previews = RenameService.generatePreviews(
            items: [RenameItem(url: dir.appendingPathComponent("a.jpg"))],
            settings: replacing("a", with: "b")
        )

        #expect(previews[0].newName == "b.jpg")
        #expect(previews[0].existsOnDisk, "b.jpg is a different file and must block")
    }

    @Test("A blocked rename leaves both files untouched")
    func blockedRenameTouchesNothing() throws {
        let dir = try makeSandbox("a.jpg", "b.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previews = RenameService.generatePreviews(
            items: [RenameItem(url: dir.appendingPathComponent("a.jpg"))],
            settings: replacing("a", with: "b")
        )
        let results = RenameService.executeRenames(previews: previews)

        #expect(!isSuccess(results[0].status))
        let listed = try visibleFiles(in: dir)
        #expect(listed == ["a.jpg", "b.jpg"], "neither file may be moved or overwritten")
    }
}
