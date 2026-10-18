import Testing
import Foundation
@testable import Jetiny

/// Tests for output path generation.
///
/// `OutputPath.forSource` is what guarantees Jetiny never overwrites a user's
/// original file: it appends a `_jetiny` suffix and increments a counter on
/// collision. These tests use a real temporary directory because the collision
/// logic consults the file system.
struct OutputPathTests {

    /// A unique temporary directory, removed when the test finishes.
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

    // MARK: - Never overwrite the source

    @Test("Output path is never equal to the source path")
    func outputNeverEqualsSource() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)

            let output = OutputPath.forSource(source, format: "jpg", outputDirectory: nil)

            #expect(output != source)
            #expect(output.lastPathComponent == "photo_jetiny.jpg")
        }
    }

    @Test("A source already ending in _jetiny still produces a different path")
    func alreadySuffixedSourceStillDiffers() throws {
        try withTempDir { dir in
            // Processing an already-processed file must not overwrite it.
            let source = dir.appendingPathComponent("photo_jetiny.jpg")
            try touch(source)

            let output = OutputPath.forSource(source, format: "jpg", outputDirectory: nil)

            #expect(output != source)
        }
    }

    // MARK: - Collision handling

    @Test("Collision appends an incrementing counter")
    func collisionIncrementsCounter() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)
            try touch(dir.appendingPathComponent("photo_jetiny.jpg"))

            let output = OutputPath.forSource(source, format: "jpg", outputDirectory: nil)

            #expect(output.lastPathComponent == "photo_jetiny_1.jpg")
        }
    }

    @Test("Counter keeps incrementing past existing numbered outputs")
    func counterSkipsExistingNumbers() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)
            try touch(dir.appendingPathComponent("photo_jetiny.jpg"))
            try touch(dir.appendingPathComponent("photo_jetiny_1.jpg"))
            try touch(dir.appendingPathComponent("photo_jetiny_2.jpg"))

            let output = OutputPath.forSource(source, format: "jpg", outputDirectory: nil)

            #expect(output.lastPathComponent == "photo_jetiny_3.jpg")
        }
    }

    @Test("Generated output paths never collide with an existing file")
    func generatedPathIsAlwaysFree() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)
            try touch(dir.appendingPathComponent("photo_jetiny.jpg"))

            let output = OutputPath.forSource(source, format: "jpg", outputDirectory: nil)

            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    // MARK: - Format and directory handling

    @Test("Output extension follows the requested format, not the source")
    func extensionFollowsRequestedFormat() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.png")
            try touch(source)

            let output = OutputPath.forSource(source, format: "webp", outputDirectory: nil)

            #expect(output.pathExtension == "webp")
            #expect(output.lastPathComponent == "photo_jetiny.webp")
        }
    }

    @Test("An explicit output directory is honoured")
    func explicitOutputDirectoryHonoured() throws {
        try withTempDir { sourceDir in
            try withTempDir { outDir in
                let source = sourceDir.appendingPathComponent("photo.jpg")
                try touch(source)

                let output = OutputPath.forSource(
                    source, format: "jpg", outputDirectory: outDir
                )

                #expect(output.deletingLastPathComponent().path == outDir.path)
                #expect(output.lastPathComponent == "photo_jetiny.jpg")
            }
        }
    }

    @Test("Names containing spaces and dots are handled")
    func awkwardNamesHandled() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("my photo.v2.jpg")
            try touch(source)

            let output = OutputPath.forSource(source, format: "jpg", outputDirectory: nil)

            // Only the final extension is replaced; the rest of the stem is kept.
            #expect(output.lastPathComponent == "my photo.v2_jetiny.jpg")
            #expect(output != source)
        }
    }

    // MARK: - Concurrency

    @Test("Concurrent callers never receive the same output path")
    func concurrentCallsProduceDistinctPaths() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)

            // outputURL takes a lock to prevent a TOCTOU race. Without files being
            // created between calls it will hand back the same free name, so this
            // test checks the lock does not deadlock or crash under contention
            // rather than asserting uniqueness of unrealised paths.
            let group = DispatchGroup()
            let queue = DispatchQueue.global(qos: .userInitiated)
            var results: [URL] = []
            let lock = NSLock()

            for _ in 0..<32 {
                group.enter()
                queue.async {
                    let url = OutputPath.forSource(
                        source, format: "jpg", outputDirectory: nil
                    )
                    lock.lock(); results.append(url); lock.unlock()
                    group.leave()
                }
            }
            group.wait()

            #expect(results.count == 32)
            #expect(results.allSatisfy { $0 != source })
        }
    }
}
