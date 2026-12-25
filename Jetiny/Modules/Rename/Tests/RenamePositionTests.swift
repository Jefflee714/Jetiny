import Testing
import Foundation
@testable import Jetiny

/// Renaming by position: count to the Nth character, then insert or remove on one
/// side of it. The Nth character itself always stays.
struct RenamePositionTests {

    // MARK: - Helpers

    private func items(_ names: String..., in dir: String = "/tmp/jetiny-position") -> [RenameItem] {
        names.map { RenameItem(url: URL(fileURLWithPath: "\(dir)/\($0)")) }
    }

    private func settings(
        _ position: Int,
        from origin: PositionSettings.Origin = .start,
        _ side: PositionSettings.Side,
        _ action: PositionSettings.Action,
        text: String = "",
        count: Int = 1
    ) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .position
        s.positionSettings.origin = origin
        s.positionSettings.position = position
        s.positionSettings.side = side
        s.positionSettings.action = action
        s.positionSettings.insertText = text
        s.positionSettings.removeCount = count
        return s
    }

    private func newName(_ name: String, _ settings: RenameSettings) -> String {
        RenameService.generatePreviews(items: items(name), settings: settings)[0].newName
    }

    // MARK: - Counting from the start

    @Test("Inserting and removing around the 4th character")
    func aroundTheFourthCharacter() {
        let name = "IMG_2026_logo.png"

        #expect(newName(name, settings(4, .before, .insert, text: "A")) == "IMGA_2026_logo.png")
        #expect(newName(name, settings(4, .after, .insert, text: "A")) == "IMG_A2026_logo.png")
        #expect(newName(name, settings(4, .before, .remove, count: 2)) == "I_2026_logo.png")
        #expect(newName(name, settings(4, .after, .remove, count: 5)) == "IMG_logo.png")
        #expect(newName(name, settings(4, .before, .removeAll)) == "_2026_logo.png")
        #expect(newName(name, settings(4, .after, .removeAll)) == "IMG_.png")
    }

    // MARK: - Counting from the end

    @Test("Counting from the end keeps before and after in reading order")
    func countingFromTheEnd() {
        let name = "IMG_2026_logo.png"

        #expect(newName(name, settings(1, from: .end, .after, .insert, text: "_v2")) == "IMG_2026_logo_v2.png")
        #expect(newName(name, settings(5, from: .end, .before, .insert, text: "X")) == "IMG_2026X_logo.png")
        #expect(newName(name, settings(5, from: .end, .before, .remove, count: 4)) == "IMG__logo.png")
        #expect(newName(name, settings(5, from: .end, .after, .removeAll)) == "IMG_2026_.png")
        #expect(newName(name, settings(5, from: .end, .before, .removeAll)) == "_logo.png")
    }

    // MARK: - Edges

    @Test("Removing more characters than there are stops at the edge of the name")
    func removalStopsAtTheEdge() {
        #expect(newName("abcdef.txt", settings(3, .before, .remove, count: 99)) == "cdef.txt")
        #expect(newName("abcdef.txt", settings(3, .after, .remove, count: 99)) == "abc.txt")
        #expect(newName("abcdef.txt", settings(3, .after, .remove, count: .max)) == "abc.txt")
    }

    @Test("The counted character stays when there is nothing beside it to remove")
    func nothingToRemoveIsUnchanged() {
        let first = RenameService.generatePreviews(items: items("abc.txt"), settings: settings(1, .before, .removeAll))
        let last = RenameService.generatePreviews(items: items("abc.txt"), settings: settings(3, .after, .removeAll))

        #expect(first[0].isUnchanged)
        #expect(last[0].isUnchanged)
    }

    @Test("Chinese characters, emoji and accents each count as one")
    func charactersAreWhatTheReaderSees() {
        #expect(newName("品牌牆設計.png", settings(2, .after, .insert, text: "-")) == "品牌-牆設計.png")
        // A family emoji is seven code points and one character.
        #expect(newName("a👨‍👩‍👧‍👦b.png", settings(2, .after, .insert, text: "-")) == "a👨‍👩‍👧‍👦-b.png")
        #expect(newName("a👨‍👩‍👧‍👦b.png", settings(3, .before, .remove, count: 1)) == "ab.png")
        // The accent stored as its own code point, the way older volumes hand it back.
        #expect(newName("cafe\u{301}1.png", settings(4, .after, .removeAll)) == "cafe\u{301}.png")
    }

    @Test("Only the name is counted, never the extension")
    func extensionIsLeftAlone() {
        #expect(newName("a.b.tar.gz", settings(1, from: .end, .after, .insert, text: "_x")) == "a.b.tar_x.gz")
        #expect(newName("README", settings(1, from: .end, .after, .insert, text: "_x")) == "README_x")
    }

    // MARK: - Names that are too short

    @Test("A name shorter than the position is skipped and says why")
    func shortNamesAreSkipped() {
        let previews = RenameService.generatePreviews(
            items: items("abc.png", "abcd.png"),
            settings: settings(4, .after, .insert, text: "X")
        )

        #expect(previews[0].skipReason == .nameTooShort)
        #expect(previews[0].isSkipped)
        #expect(previews[1].skipReason == nil)
        #expect(previews[1].newName == "abcdX.png")

        let results = RenameService.executeRenames(previews: [previews[0]])
        guard case .skipped(reason: .nameTooShort) = results[0].status else {
            Issue.record("got \(results[0].status)")
            return
        }
    }

    // MARK: - Sequential number

    @Test("A sequential number keeps names apart after everything else is removed")
    func sequentialNumber() {
        var s = settings(4, .after, .removeAll)
        let names = items("IMG_a.png", "IMG_b.png", "IMG_c.png")
        #expect(RenameService.generatePreviews(items: names, settings: s).allSatisfy { $0.hasConflict })

        s.positionSettings.addsNumber = true
        s.positionSettings.separator = ""
        s.positionSettings.startNumber = 9
        s.positionSettings.digitCount = 3
        let previews = RenameService.generatePreviews(items: names, settings: s)
        #expect(previews.map(\.newName) == ["IMG_009.png", "IMG_010.png", "IMG_011.png"])
        #expect(previews.allSatisfy { !$0.hasConflict })
    }

    @Test("A skipped file does not use up a number")
    func skippedFilesTakeNoNumber() {
        var s = settings(3, .after, .removeAll)
        s.positionSettings.addsNumber = true
        let previews = RenameService.generatePreviews(items: items("abcd.png", "x.png", "abce.png"), settings: s)

        #expect(previews[0].newName == "abc_01.png")
        #expect(previews[1].isSkipped)
        #expect(previews[2].newName == "abc_02.png")
    }

    @Test("Large start numbers are written out in full, and the largest does not crash")
    func largeNumbers() {
        for mode in [RenameMode.format, .position] {
            var s = settings(1, .after, .removeAll)
            s.mode = mode
            s.formatSettings = FormatSettings(customText: "a", separator: "_", startNumber: 20_261_225_001, digitCount: 2)
            s.positionSettings.addsNumber = true
            s.positionSettings.startNumber = 20_261_225_001
            #expect(newName("abc.png", s) == "a_20261225001.png")

            s.formatSettings.startNumber = .max
            s.positionSettings.startNumber = .max
            #expect(RenameService.generatePreviews(items: items("abc.png", "abd.png"), settings: s).count == 2)
        }
    }

    // MARK: - Hidden files

    @Test("A result that would vanish from Finder is refused")
    func namesTurningHiddenAreRefused() throws {
        let previews = RenameService.generatePreviews(
            items: items("v1.2_logo.png"), settings: settings(3, .before, .removeAll)
        )
        #expect(previews[0].newName == ".2_logo.png")
        #expect(previews[0].startsWithDot)

        let results = RenameService.executeRenames(previews: previews)
        guard case .failed(reason: .startsWithDot) = results[0].status else {
            Issue.record("got \(results[0].status)")
            return
        }
    }

    // MARK: - What the preview highlights

    @Test("The highlighted pieces spell out exactly the two names")
    func highlightedPiecesMatchTheNames() {
        var numbered = settings(4, .before, .remove, count: 2)
        numbered.positionSettings.addsNumber = true
        let cases = [
            settings(4, .before, .insert, text: "A"),
            settings(4, .after, .remove, count: 5),
            settings(4, .after, .removeAll),
            settings(1, from: .end, .after, .insert, text: "_v2  "),
            settings(1, .before, .insert, text: "  x"),
            settings(1, .before, .insert, text: "  "),
            settings(1, from: .end, .after, .insert, text: "  "),
            numbered,
        ]

        for (name, s) in cases.flatMap({ c in ["IMG_2026_logo.png", "IMG  27.png", "README", " a b "].map { ($0, c) } }) {
            let preview = RenameService.generatePreviews(items: items(name), settings: s)[0]
            guard !preview.isSkipped else { continue }
            #expect(preview.originalParts.map(\.text).joined() == name)
            #expect(preview.newParts.map(\.text).joined() == preview.newName)
        }
    }

    @Test("Removed and inserted text is marked as such")
    func highlightKinds() {
        let removed = RenameService.generatePreviews(
            items: items("IMG_2026_logo.png"), settings: settings(4, .after, .remove, count: 5)
        )[0]
        #expect(removed.originalParts.filter { $0.kind == .removed }.map(\.text) == ["2026_"])
        #expect(removed.newParts.allSatisfy { $0.kind == .kept })

        let inserted = RenameService.generatePreviews(
            items: items("IMG_2026_logo.png"), settings: settings(4, .after, .insert, text: "A")
        )[0]
        #expect(inserted.originalParts.allSatisfy { $0.kind == .kept })
        #expect(inserted.newParts.filter { $0.kind == .inserted }.map(\.text) == ["A"])
    }
}
