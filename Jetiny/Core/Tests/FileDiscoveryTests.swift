import Testing
import Foundation
@testable import Jetiny

/// Tests for the shared directory walk.
///
/// `FileDiscovery` was extracted from two byte-identical copies living in two
/// modules. Every module's file scanning now goes through it, so a regression
/// here is a regression everywhere — and it runs over the user's own directory
/// tree. These tests use a real temporary directory because every rule being
/// checked (hidden files, packages, symlinks, the limit) is a file-system fact.
struct FileDiscoveryTests {

    private func withTempDir(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JetinyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func touch(_ url: URL) throws {
        try Data().write(to: url)
    }

    /// Collect plain URLs, accepting everything — the shape a module that takes
    /// any file type would use.
    private func discoverAll(_ urls: [URL], limit: Int = FileDiscovery.defaultLimit) -> [URL] {
        FileDiscovery.discover(at: urls, limit: limit) { $0 }
    }

    // MARK: - Walking

    @Test("A directory is walked recursively")
    func walksRecursively() throws {
        try withTempDir { dir in
            let nested = dir.appendingPathComponent("a/b", isDirectory: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try touch(dir.appendingPathComponent("top.txt"))
            try touch(nested.appendingPathComponent("deep.txt"))

            let names = discoverAll([dir]).map(\.lastPathComponent).sorted()
            #expect(names == ["deep.txt", "top.txt"])
        }
    }

    @Test("A file passed directly is taken without being walked")
    func acceptsPlainFile() throws {
        try withTempDir { dir in
            let file = dir.appendingPathComponent("one.txt")
            try touch(file)

            #expect(discoverAll([file]).map(\.lastPathComponent) == ["one.txt"])
        }
    }

    @Test("A URL that does not exist is skipped rather than failing the scan")
    func skipsMissingURL() throws {
        try withTempDir { dir in
            let real = dir.appendingPathComponent("real.txt")
            try touch(real)
            let ghost = dir.appendingPathComponent("ghost.txt")

            #expect(discoverAll([ghost, real]).map(\.lastPathComponent) == ["real.txt"])
        }
    }

    // MARK: - What gets skipped

    @Test("Hidden files and .DS_Store are skipped")
    func skipsHiddenAndSystemFiles() throws {
        try withTempDir { dir in
            try touch(dir.appendingPathComponent("visible.txt"))
            try touch(dir.appendingPathComponent(".hidden"))
            try touch(dir.appendingPathComponent(".DS_Store"))

            #expect(discoverAll([dir]).map(\.lastPathComponent) == ["visible.txt"])
        }
    }

    @Test("A symlink pointing at nothing is skipped")
    func skipsBrokenSymlink() throws {
        try withTempDir { dir in
            try touch(dir.appendingPathComponent("real.txt"))
            try FileManager.default.createSymbolicLink(
                at: dir.appendingPathComponent("broken.txt"),
                withDestinationURL: dir.appendingPathComponent("nowhere.txt")
            )

            #expect(discoverAll([dir]).map(\.lastPathComponent) == ["real.txt"])
        }
    }

    @Test("Directories themselves are never returned as items")
    func doesNotReturnDirectories() throws {
        try withTempDir { dir in
            let sub = dir.appendingPathComponent("sub", isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try touch(sub.appendingPathComponent("file.txt"))

            #expect(discoverAll([dir]).map(\.lastPathComponent) == ["file.txt"])
        }
    }

    // MARK: - The make closure decides acceptance

    @Test("Returning nil from make rejects a file")
    func makeCanReject() throws {
        try withTempDir { dir in
            try touch(dir.appendingPathComponent("keep.txt"))
            try touch(dir.appendingPathComponent("drop.bin"))

            let kept: [URL] = FileDiscovery.discover(at: [dir]) { url in
                url.pathExtension == "txt" ? url : nil
            }
            #expect(kept.map(\.lastPathComponent) == ["keep.txt"])
        }
    }

    @Test("A rejected file does not consume the limit")
    func rejectedFilesDoNotCountTowardLimit() throws {
        try withTempDir { dir in
            for i in 0..<5 { try touch(dir.appendingPathComponent("drop\(i).bin")) }
            for i in 0..<2 { try touch(dir.appendingPathComponent("keep\(i).txt")) }

            let kept: [URL] = FileDiscovery.discover(at: [dir], limit: 2) { url in
                url.pathExtension == "txt" ? url : nil
            }
            #expect(kept.count == 2)
        }
    }

    // MARK: - Limit

    @Test("The limit caps how many items one scan returns")
    func respectsLimit() throws {
        try withTempDir { dir in
            for i in 0..<10 { try touch(dir.appendingPathComponent("f\(i).txt")) }

            #expect(discoverAll([dir], limit: 3).count == 3)
        }
    }

    @Test("The limit is shared across several inputs, not applied per input")
    func limitIsSharedAcrossInputs() throws {
        try withTempDir { dir in
            let a = dir.appendingPathComponent("a", isDirectory: true)
            let b = dir.appendingPathComponent("b", isDirectory: true)
            for sub in [a, b] {
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                for i in 0..<4 { try touch(sub.appendingPathComponent("f\(i).txt")) }
            }

            #expect(discoverAll([a, b], limit: 5).count == 5)
        }
    }

    @Test("An empty input list yields nothing")
    func emptyInput() {
        #expect(discoverAll([]).isEmpty)
    }
}
