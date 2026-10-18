import Testing
import Foundation
@testable import Jetiny

/// When a target name is currently held by *another file in the same batch*.
///
/// The preview exempts those from the "already exists" check, on the reasoning
/// that the file holding the name is about to be moved away. That reasoning only
/// holds if it really does move. A source that stays put — unchanged, skipped, or
/// blocked — is a real obstacle, and exempting it produced a green preview that
/// failed the moment the user pressed start.
///
/// These tests touch the disk: the check being exercised is a `stat`.
struct RenameSourceCollisionTests {

    // MARK: - Helpers

    private func makeSandbox(_ names: String...) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            FileManager.default.createFile(
                atPath: dir.appendingPathComponent(name).path, contents: Data(name.utf8)
            )
        }
        return dir
    }

    private func items(_ names: [String], in dir: URL) -> [RenameItem] {
        names.map { RenameItem(url: dir.appendingPathComponent($0)) }
    }

    private func replacing(_ find: String, with replacement: String) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .replaceText
        s.replaceSettings = ReplaceTextSettings(
            findText: find, replaceText: replacement, caseSensitive: true
        )
        return s
    }

    private func prefixing(_ prefix: String) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .addText
        s.addTextSettings = AddTextSettings(prefix: prefix, suffix: "")
        return s
    }

    private func visibleFiles(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }

    private func isSuccess(_ status: RenameResultStatus) -> Bool {
        if case .success = status { return true }
        return false
    }

    // MARK: - A source that stays put is a real obstacle

    @Test("A target held by an unchanged source is reported as existing")
    func targetHeldByUnchangedSourceIsFlagged() throws {
        let dir = try makeSandbox("a.jpg", "b.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        // a.jpg → b.jpg, but b.jpg contains no "a", so b.jpg never moves.
        let previews = RenameService.generatePreviews(
            items: items(["a.jpg", "b.jpg"], in: dir),
            settings: replacing("a", with: "b")
        )

        #expect(previews[0].newName == "b.jpg")
        #expect(previews[1].isUnchanged || previews[1].isSkipped, "b.jpg must not move")
        #expect(previews[0].existsOnDisk, "b.jpg stays put, so the name is not free")
    }

    @Test("The preview verdict matches what execution actually does")
    func previewMatchesExecution() throws {
        let dir = try makeSandbox("a.jpg", "b.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let previews = RenameService.generatePreviews(
            items: items(["a.jpg", "b.jpg"], in: dir),
            settings: replacing("a", with: "b")
        )
        let results = RenameService.executeRenames(previews: previews)

        // The point of the test: a green preview must not turn into a failure here.
        #expect(previews[0].existsOnDisk)
        #expect(!isSuccess(results[0].status))
        let listed = try visibleFiles(in: dir)
        #expect(listed == ["a.jpg", "b.jpg"], "both files stay put; got \(listed)")
    }

    // MARK: - A source that really does move still frees its name

    @Test("A target held by a source that moves away is not flagged")
    func targetHeldByMovingSourceIsAllowed() throws {
        let dir = try makeSandbox("a.jpg", "xa.jpg")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Prefix "x": xa.jpg → xxa.jpg frees the name, then a.jpg → xa.jpg fits.
        // Order matters to execution, so hand them over in the order that works.
        let previews = RenameService.generatePreviews(
            items: items(["xa.jpg", "a.jpg"], in: dir),
            settings: prefixing("x")
        )

        #expect(previews.map(\.newName) == ["xxa.jpg", "xa.jpg"])
        #expect(previews.allSatisfy { !$0.existsOnDisk }, "xa.jpg is on its way out")

        let results = RenameService.executeRenames(previews: previews)
        #expect(results.allSatisfy { isSuccess($0.status) })
        let listed = try visibleFiles(in: dir)
        #expect(listed == ["xa.jpg", "xxa.jpg"], "got \(listed)")
    }
}
