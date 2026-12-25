import Testing
import Foundation
@testable import Jetiny

/// Batches in which one file's new name is another file's current name.
///
/// Every file here holds its own original name as its content, so a test can tell
/// not only that the right names exist but that the right file ended up under each.
struct RenameOrderTests {

    // MARK: - Helpers

    private func makeSandbox(_ names: [String]) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-order-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            try Data(name.utf8).write(to: dir.appendingPathComponent(name))
        }
        return dir
    }

    private func items(_ names: [String], in dir: URL) -> [RenameItem] {
        names.map { RenameItem(url: dir.appendingPathComponent($0)) }
    }

    /// Name → the name that file had at the beginning. Hidden files are included on
    /// purpose: a leftover temporary name must not be able to hide.
    private func contents(of dir: URL) throws -> [String: String] {
        var found: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where name != ".DS_Store" {
            found[name] = String(decoding: try Data(contentsOf: dir.appendingPathComponent(name)), as: UTF8.self)
        }
        return found
    }

    private func untouched(_ names: [String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: names.map { ($0, $0) })
    }

    private func isSuccess(_ result: RenameResult) -> Bool {
        if case .success = result.status { return true }
        return false
    }

    private func formatting(_ text: String) -> RenameSettings {
        var s = RenameSettings()
        s.mode = .format
        s.formatSettings = FormatSettings(customText: text, separator: "_", startNumber: 1, digitCount: 2)
        return s
    }

    private func record(_ results: [RenameResult]) -> RenameUndoRecord {
        RenameUndoRecord(entries: results.compactMap { result in
            result.newURL.map { (newURL: $0, originalURL: result.originalURL) }
        }, timestamp: Date())
    }

    private struct Refused: Error {}

    // MARK: - Names already in use within the batch

    @Test("Ten numbered files in any order take each other's names, and undo restores them")
    func numberedFilesRenumbered() throws {
        let names = (1...10).map { String(format: "IMG_%02d.jpg", $0) }

        for round in 0..<20 {
            let dir = try makeSandbox(names)
            defer { try? FileManager.default.removeItem(at: dir) }
            // The first round is a plain reversal: five pairs trading names.
            let order = round == 0 ? names.reversed() : names.shuffled()

            let previews = RenameService.generatePreviews(items: items(order, in: dir), settings: formatting("IMG"))
            #expect(previews.allSatisfy { !$0.existsOnDisk && !$0.hasConflict })

            let results = RenameService.executeRenames(previews: previews)
            #expect(results.map(\.originalURL) == previews.map(\.item.url), "results keep the list's order")
            for (result, preview) in zip(results, previews) {
                #expect(isSuccess(result) || preview.isUnchanged, "\(order): \(result.status)")
            }
            let expected = Dictionary(uniqueKeysWithValues: zip(names, order))
            #expect(try contents(of: dir) == expected)

            let undone = RenameService.undoRenames(record: record(results))
            #expect(undone.allSatisfy { $0.reverted })
            #expect(try contents(of: dir) == untouched(names))
        }
    }

    @Test("The same with names that differ only in case")
    func numberedFilesRenumberedInAnotherCase() throws {
        let names = (1...10).map { String(format: "img_%02d.jpg", $0) }
        let dir = try makeSandbox(names)
        defer { try? FileManager.default.removeItem(at: dir) }

        let order = Array(names[3...] + names[..<3])
        let previews = RenameService.generatePreviews(items: items(order, in: dir), settings: formatting("IMG"))
        #expect(previews.allSatisfy { !$0.existsOnDisk }, "every one of those names is about to be free")

        let results = RenameService.executeRenames(previews: previews)
        #expect(results.allSatisfy { isSuccess($0) })
        let expected = Dictionary(uniqueKeysWithValues: zip(names.map { "IMG" + $0.dropFirst(3) }, order))
        #expect(try contents(of: dir) == expected)

        #expect(RenameService.undoRenames(record: record(results)).allSatisfy { $0.reverted })
        #expect(try contents(of: dir) == untouched(names))
    }

    @Test("Removing everything before a character works in either list order",
          arguments: [["112.jpg", "12.jpg"], ["12.jpg", "112.jpg"]])
    func shorteningIntoEachOther(order: [String]) throws {
        let dir = try makeSandbox(order)
        defer { try? FileManager.default.removeItem(at: dir) }
        var s = RenameSettings()
        s.mode = .position
        s.positionSettings.position = 2
        s.positionSettings.side = .before
        s.positionSettings.action = .removeAll

        let results = RenameService.executeRenames(
            previews: RenameService.generatePreviews(items: items(order, in: dir), settings: s)
        )

        #expect(results.allSatisfy { isSuccess($0) })
        #expect(try contents(of: dir) == ["12.jpg": "112.jpg", "2.jpg": "12.jpg"])
    }

    @Test("A file whose name is far too long to extend can still trade names")
    func longNamesCanTrade() throws {
        // 255 letters each, so there is no room to add anything to the name.
        let names = ["1", "2"].map { String(repeating: "x", count: 250) + $0 + ".jpg" }
        let dir = try makeSandbox(names)
        defer { try? FileManager.default.removeItem(at: dir) }

        let urls = names.map { dir.appendingPathComponent($0) }
        let outcomes = RenameMover.run([
            .init(source: urls[0], target: urls[1]), .init(source: urls[1], target: urls[0]),
        ])

        #expect(outcomes == [.moved, .moved])
        #expect(try contents(of: dir) == [names[0]: names[1], names[1]: names[0]])
    }

    // MARK: - Failing halfway

    @Test("A trade that fails halfway leaves every file under its original name")
    func failedTradeIsPutBack() throws {
        let names = ["IMG_01.jpg", "IMG_02.jpg", "IMG_03.jpg", "IMG_04.jpg"]
        // 1→2→3→4→1, so one file has to step aside. Refuse each move in turn; the
        // moves that put things back are allowed.
        for refused in 1...5 {
            let dir = try makeSandbox(names)
            defer { try? FileManager.default.removeItem(at: dir) }
            let moves = names.indices.map { i in
                RenameMover.Move(
                    source: dir.appendingPathComponent(names[i]),
                    target: dir.appendingPathComponent(names[(i + 1) % names.count])
                )
            }

            var attempt = 0
            let outcomes = RenameMover.run(moves) { source, target in
                attempt += 1
                if attempt == refused { throw Refused() }
                try FileManager.default.moveItem(at: source, to: target)
            }

            #expect(try contents(of: dir) == untouched(names), "refusing move \(refused)")
            #expect(!outcomes.contains(.moved))
        }
    }

    @Test("A file the system refuses to rename holds up its trade and nothing else")
    func lockedFileInATrade() throws {
        let names = ["a.jpg", "b.jpg", "c.jpg", "other.jpg"]
        let dir = try makeSandbox(names)
        let locked = dir.appendingPathComponent("b.jpg")
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)

        func move(_ from: String, _ to: String) -> RenameMover.Move {
            .init(source: dir.appendingPathComponent(from), target: dir.appendingPathComponent(to))
        }
        let outcomes = RenameMover.run([
            move("a.jpg", "b.jpg"), move("b.jpg", "c.jpg"), move("c.jpg", "a.jpg"), move("other.jpg", "new.jpg"),
        ])

        #expect(outcomes[3] == .moved)
        #expect(!outcomes[..<3].contains(.moved))
        #expect(try contents(of: dir) == [
            "a.jpg": "a.jpg", "b.jpg": "b.jpg", "c.jpg": "c.jpg", "new.jpg": "other.jpg",
        ])
    }

    @Test("A file that cannot be put back is reported where it really is, and undo can still fetch it")
    func strandedFileIsReported() throws {
        let dir = try makeSandbox(["a.jpg", "b.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.jpg"), b = dir.appendingPathComponent("b.jpg")

        // Only the first move, which sets one file aside, goes through.
        var attempt = 0
        let outcomes = RenameMover.run([.init(source: a, target: b), .init(source: b, target: a)]) { source, target in
            attempt += 1
            if attempt > 1 { throw Refused() }
            try FileManager.default.moveItem(at: source, to: target)
        }

        guard case .stranded(let url) = outcomes.first(where: { if case .stranded = $0 { true } else { false } }) else {
            Issue.record("got \(outcomes)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(!url.lastPathComponent.hasPrefix("."), "it has to be visible in Finder")

        let original = outcomes[0] == .stranded(at: url) ? a : b
        let undone = RenameService.undoRenames(
            record: RenameUndoRecord(entries: [(newURL: url, originalURL: original)], timestamp: Date())
        )
        #expect(undone.allSatisfy { $0.reverted })
        #expect(try contents(of: dir) == untouched(["a.jpg", "b.jpg"]))
    }

    @Test("A chain that cannot start leaves the files behind it alone")
    func chainBehindAnOccupiedName() throws {
        let dir = try makeSandbox(["1.jpg", "2.jpg", "3.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

        // 3.jpg is not part of the batch and never moves.
        let outcomes = RenameMover.run([
            .init(source: url("1.jpg"), target: url("2.jpg")), .init(source: url("2.jpg"), target: url("3.jpg")),
        ])

        #expect(outcomes == [.failed(.targetFileExists), .failed(.targetFileExists)])
        #expect(try contents(of: dir) == untouched(["1.jpg", "2.jpg", "3.jpg"]))
    }

    @Test("Undo reports a file it could not move back instead of guessing from the disk")
    func undoReportsWhereFilesAre() throws {
        // Two files traded names, and since then something else took a.jpg away.
        let dir = try makeSandbox(["b.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.jpg"), b = dir.appendingPathComponent("b.jpg")

        let undone = RenameService.undoRenames(record: RenameUndoRecord(
            entries: [(newURL: b, originalURL: a), (newURL: a, originalURL: b)], timestamp: Date()
        ))

        #expect(undone.contains { !$0.reverted })
        let left = try contents(of: dir)
        #expect(left.values.sorted() == ["b.jpg"], "the remaining file is still there")
        #expect(left[undone[0].currentURL.lastPathComponent] == "b.jpg", "and it is where undo says it is")
    }

    @Test("Two files after the same name at the same instant both survive")
    func simultaneousRenames() throws {
        // One round proves nothing, because the two have to meet within microseconds.
        for round in 0..<300 {
            let dir = try makeSandbox(["a.jpg", "b.jpg"])
            defer { try? FileManager.default.removeItem(at: dir) }
            let wanted = dir.appendingPathComponent("wanted.jpg")

            let lock = NSLock()
            nonisolated(unsafe) var outcomes: [RenameMover.Outcome] = []
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                let source = dir.appendingPathComponent(["a.jpg", "b.jpg"][index])
                let outcome = RenameMover.run([.init(source: source, target: wanted)])
                lock.withLock { outcomes += outcome }
            }

            #expect(try contents(of: dir).values.sorted() == ["a.jpg", "b.jpg"], "round \(round)")
            #expect(
                outcomes.contains(.moved) && outcomes.contains(.failed(.targetFileExists)),
                "round \(round): \(outcomes)"
            )
        }
    }

    // MARK: - List order

    @Test("Files from a folder are listed the way Finder sorts them")
    func discoveryIsSorted() throws {
        let dir = try makeSandbox(["IMG_10.jpg", "IMG_2.jpg", "IMG_1.jpg", "b.txt", "a.txt"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let sub = dir.appendingPathComponent("A-sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data().write(to: sub.appendingPathComponent("0.jpg"))

        let found = RenameService.discoverFiles(at: [dir]).map(\.fileName)
        #expect(found == ["a.txt", "b.txt", "IMG_1.jpg", "IMG_2.jpg", "IMG_10.jpg", "0.jpg"])
    }
}
