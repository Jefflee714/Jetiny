import Testing
import Foundation
@testable import Jetiny

/// Tests for output path generation.
///
/// `OutputPath.reserve` is what guarantees Jetiny never overwrites a user's
/// original file: it never hands out the source's own name or one that is taken,
/// on disk or by a conversion still running. These tests use a real temporary
/// directory because the collision logic consults the file system.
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

    /// The name a single conversion would get, with nothing else running.
    private func outputURL(
        for source: URL,
        format: String,
        outputDirectory: URL? = nil,
        addsSuffix: Bool = true
    ) throws -> URL {
        let reservation = try OutputPath.reserve(
            for: source, format: format, outputDirectory: outputDirectory, addsSuffix: addsSuffix
        )
        reservation.release()
        return reservation.url
    }

    // MARK: - Never overwrite the source

    @Test("Output path is never equal to the source path")
    func outputNeverEqualsSource() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)

            let output = try outputURL(for: source, format: "jpg")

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

            let output = try outputURL(for: source, format: "jpg")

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

            let output = try outputURL(for: source, format: "jpg")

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

            let output = try outputURL(for: source, format: "jpg")

            #expect(output.lastPathComponent == "photo_jetiny_3.jpg")
        }
    }

    @Test("Generated output paths never collide with an existing file")
    func generatedPathIsAlwaysFree() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)
            try touch(dir.appendingPathComponent("photo_jetiny.jpg"))

            let output = try outputURL(for: source, format: "jpg")

            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    // MARK: - Format and directory handling

    @Test("Output extension follows the requested format, not the source")
    func extensionFollowsRequestedFormat() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.png")
            try touch(source)

            let output = try outputURL(for: source, format: "webp")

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

                let output = try outputURL(for: source, format: "jpg", outputDirectory: outDir)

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

            let output = try outputURL(for: source, format: "jpg")

            // Only the final extension is replaced; the rest of the stem is kept.
            #expect(output.lastPathComponent == "my photo.v2_jetiny.jpg")
            #expect(output != source)
        }
    }

    // MARK: - Without the suffix

    @Test("Without the suffix, converting to another format keeps the source's name")
    func noSuffixKeepsName() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try touch(source)

            let output = try outputURL(for: source, format: "webp", addsSuffix: false)

            #expect(output.lastPathComponent == "logo.webp")
        }
    }

    @Test("Without the suffix, converting to the same format is numbered, never the source itself")
    func noSuffixNeverEqualsSource() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")
            try touch(source)

            #expect(try outputURL(for: source, format: "png", addsSuffix: false).lastPathComponent == "logo_1.png")

            try touch(dir.appendingPathComponent("logo_1.png"))
            #expect(try outputURL(for: source, format: "png", addsSuffix: false).lastPathComponent == "logo_2.png")
        }
    }

    @Test("Without the suffix, an extension that differs only in case still counts as the source")
    func noSuffixIgnoresExtensionCase() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("Logo.PNG")
            try touch(source)

            #expect(try outputURL(for: source, format: "png", addsSuffix: false).lastPathComponent == "Logo_1.png")
        }
    }

    @Test("The source's name is off limits even when the source cannot be seen on disk")
    func sourceNameIsOffLimitsWithoutTheFile() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("logo.png")   // never created

            let output = try outputURL(for: source, format: "png", addsSuffix: false)

            #expect(output.lastPathComponent == "logo_1.png")
        }
    }

    // MARK: - Reservations

    @Test("A name stays taken until its reservation is released")
    func reservedNameIsNotHandedOutAgain() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)

            let first = try OutputPath.reserve(for: source, format: "jpg", outputDirectory: nil)
            #expect(first.url.lastPathComponent == "photo_jetiny.jpg")
            #expect(try outputURL(for: source, format: "jpg").lastPathComponent == "photo_jetiny_1.jpg")

            // Failed without writing anything: the name is free again.
            first.release()
            #expect(try outputURL(for: source, format: "jpg").lastPathComponent == "photo_jetiny.jpg")
        }
    }

    @Test("Releasing twice does not free a name someone else has reserved since")
    func secondReleaseIsHarmless() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)

            let first = try OutputPath.reserve(for: source, format: "jpg", outputDirectory: nil)
            first.release()
            let second = try OutputPath.reserve(for: source, format: "jpg", outputDirectory: nil)
            defer { second.release() }
            #expect(second.url == first.url)

            first.release()
            #expect(try outputURL(for: source, format: "jpg").lastPathComponent == "photo_jetiny_1.jpg")
        }
    }

    @Test("Names that differ only in case or Unicode composition share one reservation")
    func reservationsFollowTheFileSystemsIdeaOfEqual() throws {
        try withTempDir { dir in
            let upper = try OutputPath.reserve(
                for: dir.appendingPathComponent("IMG.jpg"), format: "jpg", outputDirectory: nil
            )
            defer { upper.release() }
            #expect(try outputURL(for: dir.appendingPathComponent("img.png"), format: "jpg")
                .lastPathComponent == "img_jetiny_1.jpg")

            let composed = try OutputPath.reserve(
                for: dir.appendingPathComponent("caf\u{E9}.jpg"), format: "jpg", outputDirectory: nil
            )
            defer { composed.release() }
            #expect(try outputURL(for: dir.appendingPathComponent("cafe\u{301}.png"), format: "jpg")
                .lastPathComponent.hasSuffix("_jetiny_1.jpg"))
        }
    }

    @Test("A folder reached through a symlink is the same folder")
    func reservationsSeeThroughSymlinks() throws {
        try withTempDir { dir in
            let real = dir.appendingPathComponent("real", isDirectory: true)
            let alias = dir.appendingPathComponent("alias", isDirectory: true)
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
            let source = dir.appendingPathComponent("photo.jpg")

            let first = try OutputPath.reserve(for: source, format: "jpg", outputDirectory: real)
            defer { first.release() }

            #expect(try outputURL(for: source, format: "jpg", outputDirectory: alias)
                .lastPathComponent == "photo_jetiny_1.jpg")
        }
    }

    @Test("Running out of numbers fails instead of returning a name that is taken")
    func exhaustedNumbersFail() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)
            for name in ["photo_jetiny.jpg", "photo_jetiny_1.jpg", "photo_jetiny_2.jpg"] {
                try touch(dir.appendingPathComponent(name))
            }

            #expect(throws: OutputPath.Failure.noFreeName) {
                try OutputPath.reserve(for: source, format: "jpg", outputDirectory: nil, maxAttempts: 2)
            }
            #expect(!OutputPath.Failure.noFreeName.localizedDescription.isEmpty)
        }
    }

    // MARK: - Concurrency

    @Test("Concurrent callers never receive the same output path")
    func concurrentCallsProduceDistinctPaths() throws {
        try withTempDir { dir in
            let source = dir.appendingPathComponent("photo.jpg")
            try touch(source)

            // Nothing is written in between, so only the reservations can keep
            // the callers apart.
            let lock = NSLock()
            var reservations: [OutputPath.Reservation] = []
            DispatchQueue.concurrentPerform(iterations: 32) { _ in
                guard let reservation = try? OutputPath.reserve(
                    for: source, format: "jpg", outputDirectory: nil
                ) else { return }
                lock.lock(); reservations.append(reservation); lock.unlock()
            }
            defer { reservations.forEach { $0.release() } }

            #expect(reservations.count == 32)
            #expect(Set(reservations.map(\.url)).count == 32)
            #expect(reservations.allSatisfy { $0.url != source })
        }
    }
}
