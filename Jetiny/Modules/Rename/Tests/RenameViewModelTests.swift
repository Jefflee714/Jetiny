import Testing
import Foundation
@testable import Jetiny

/// A whole round through the view model: list, preview, rename, undo.
///
/// The list has to follow the files, because the next preview and the next rename
/// start from what it says.
@MainActor
struct RenameViewModelTests {

    private func preview(_ model: RenameViewModel, showing names: [String]) async throws {
        model.regeneratePreviews()
        for _ in 0..<100 where model.previews.map(\.newName) != names {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(model.previews.map(\.newName) == names)
    }

    private func files(in dir: URL) throws -> [String: String] {
        var found: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where name != ".DS_Store" {
            found[name] = String(decoding: try Data(contentsOf: dir.appendingPathComponent(name)), as: UTF8.self)
        }
        return found
    }

    @Test("Renaming by position and undoing it keeps files and list in step")
    func renameAndUndo() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // "7.jpg" is too short for the second character and sits in the middle, where
        // a list rebuilt in another order would show.
        let names = ["12.jpg", "7.jpg", "112.jpg", "3112.jpg"]
        for name in names { try Data(name.utf8).write(to: dir.appendingPathComponent(name)) }

        let model = RenameViewModel()
        model.renameItems = names.map { RenameItem(url: dir.appendingPathComponent($0)) }
        model.settings.mode = .position
        model.settings.positionSettings.position = 2
        model.settings.positionSettings.side = .before
        model.settings.positionSettings.action = .removeAll
        try await preview(model, showing: ["2.jpg", "7.jpg", "12.jpg", "112.jpg"])
        #expect(model.validCount == 3)
        #expect(model.skippedCount == 1)

        await model.startRenaming()
        #expect(model.successCount == 3)
        #expect(model.failedResults.isEmpty)
        #expect(try files(in: dir) == [
            "2.jpg": "12.jpg", "7.jpg": "7.jpg", "12.jpg": "112.jpg", "112.jpg": "3112.jpg",
        ])
        #expect(model.renameItems.map(\.fileName) == ["2.jpg", "7.jpg", "12.jpg", "112.jpg"])
        #expect(model.canUndo)

        await model.undoLastRename()
        #expect(try files(in: dir) == Dictionary(uniqueKeysWithValues: names.map { ($0, $0) }))
        #expect(model.renameItems.map(\.fileName) == names)
        #expect(!model.canUndo)
    }

    @Test("Undo still works for files taken off the list in the meantime")
    func undoAfterClearing() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["a.jpg", "b.jpg"] { try Data(name.utf8).write(to: dir.appendingPathComponent(name)) }

        let model = RenameViewModel()
        model.renameItems = ["a.jpg", "b.jpg"].map { RenameItem(url: dir.appendingPathComponent($0)) }
        model.settings.formatSettings.customText = "x"
        try await preview(model, showing: ["x_01.jpg", "x_02.jpg"])
        await model.startRenaming()
        model.clearAll()

        await model.undoLastRename()
        #expect(try files(in: dir) == ["a.jpg": "a.jpg", "b.jpg": "b.jpg"])
        #expect(model.renameItems.map(\.fileName) == ["a.jpg", "b.jpg"])
    }

    /// Enough files that there is time to press something while they are being moved.
    private func manyFiles(_ body: (_ model: RenameViewModel, _ dir: URL, _ names: [String]) async throws -> Void) async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let names = (1...400).map { String(format: "DSC%04d.jpg", $0) }
        for name in names { try Data(name.utf8).write(to: dir.appendingPathComponent(name)) }

        let model = RenameViewModel()
        model.renameItems = names.map { RenameItem(url: dir.appendingPathComponent($0)) }
        model.settings.mode = .addText
        try await rename(model, prefix: "1-")
        try await body(model, dir, names)
    }

    private func rename(_ model: RenameViewModel, prefix: String) async throws {
        model.settings.addTextSettings = AddTextSettings(prefix: prefix, suffix: "")
        try await preview(model, showing: model.renameItems.map { prefix + $0.fileName })
        await model.startRenaming()
        model.dismissResults()
    }

    @Test("While files are being renamed, neither undo nor clear does anything")
    func busyRenaming() async throws {
        try await manyFiles { model, dir, names in
            async let second: Void = rename(model, prefix: "2-")
            while !model.isProcessing { await Task.yield() }

            #expect(!model.canUndo)
            await model.undoLastRename()
            model.clearAll()
            #expect(model.isProcessing, "the second batch has to be running still, or this shows nothing")
            #expect(model.renameItems.count == names.count)
            try await second

            // The undo that was pressed too early must not have used up the record.
            #expect(try Set(files(in: dir).keys) == Set(names.map { "2-1-" + $0 }))
            await model.undoLastRename()
            #expect(try files(in: dir) == Dictionary(uniqueKeysWithValues: names.map { ("1-" + $0, $0) }))
        }
    }

    @Test("While a batch is being undone, neither rename nor clear does anything")
    func busyUndoing() async throws {
        try await manyFiles { model, dir, names in
            try await preview(model, showing: names.map { "1-1-" + $0 })
            async let undo: Void = model.undoLastRename()
            while !model.isUndoing { await Task.yield() }

            #expect(!model.canUndo && model.validCount == names.count, "only the undo is in the way")
            await model.startRenaming()
            model.clearAll()
            #expect(model.isUndoing, "the undo has to be running still, or this shows nothing")
            #expect(!model.showResults && model.renameItems.count == names.count)
            await undo

            #expect(try files(in: dir) == Dictionary(uniqueKeysWithValues: names.map { ($0, $0) }))
            #expect(model.renameItems.map(\.fileName) == names)
        }
    }
}
