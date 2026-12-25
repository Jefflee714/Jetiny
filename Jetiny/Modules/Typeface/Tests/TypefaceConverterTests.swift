import Foundation
import Testing
@testable import Jetiny

/// Files going in and out of real folders.
struct TypefaceConverterTests {

    private func sandbox(_ files: [String: [UInt8]]) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jetiny-font-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, bytes) in files { try Data(bytes).write(to: dir.appendingPathComponent(name)) }
        return dir
    }

    private func names(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0 != ".DS_Store" }.sorted()
    }

    private func leftovers() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: TypefaceConverter.tempDirectory.path)) ?? []
    }

    @Test("Results keep the name, are numbered when it is taken, and leave the source alone")
    func naming() throws {
        let original = try FontSamples.bytes(FontSamples.trueType)
        let dir = try sandbox(["My Font.ttf": original, "My Font.woff": [1, 2, 3]])
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("My Font.ttf")

        for format in [TypefaceFormat.woff2, .woff2, .woff] {
            _ = try TypefaceConverter.convert(source, to: format, outputDirectory: nil)
        }

        #expect(try names(in: dir) == ["My Font.ttf", "My Font.woff", "My Font.woff2", "My Font_1.woff", "My Font_1.woff2"])
        #expect(try FontSamples.bytes(source) == original)
        #expect(try FontSamples.bytes(dir.appendingPathComponent("My Font.woff")) == [1, 2, 3])
    }

    @Test("A web font goes back to the type it was made as, in the folder asked for")
    func restoring() throws {
        let ttf = try TypefaceConverter.read(FontSamples.trueType).font
        let otf = try TypefaceConverter.read(FontSamples.cubic).font
        let dir = try sandbox([
            "a.woff2": try TypefaceConverter.encode(ttf, as: .woff2), "b.woff": try TypefaceConverter.encode(otf, as: .woff),
        ])
        let output = try sandbox([:])
        defer { for each in [dir, output] { try? FileManager.default.removeItem(at: each) } }

        for name in ["a.woff2", "b.woff"] {
            _ = try TypefaceConverter.convert(dir.appendingPathComponent(name), to: .desktop, outputDirectory: output)
        }
        #expect(try names(in: output) == ["a.ttf", "b.otf"])
        #expect(try names(in: dir) == ["a.woff2", "b.woff"])
    }

    @Test("A font that is in the format already is left alone, going by its content")
    func alreadyInFormat() throws {
        let woff2 = try TypefaceConverter.encode(try TypefaceConverter.read(FontSamples.cubic).font, as: .woff2)
        let dir = try sandbox(["a.woff2": woff2, "misnamed.ttf": woff2])
        defer { try? FileManager.default.removeItem(at: dir) }

        for name in ["a.woff2", "misnamed.ttf"] {
            let source = dir.appendingPathComponent(name)
            #expect(try TypefaceConverter.convert(source, to: .woff2, outputDirectory: nil) == .alreadyInFormat)
        }
        #expect(try names(in: dir) == ["a.woff2", "misnamed.ttf"])
    }

    @Test("What is not a usable font fails with the reason and leaves nothing behind")
    func unusableFiles() throws {
        let font = try FontSamples.bytes(FontSamples.trueType)
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]
        let cases: [(name: String, bytes: [UInt8], failure: TypefaceFailure)] = [
            ("empty.ttf", [], .notAFont),
            ("picture.ttf", png, .notAFont),
            ("cut.ttf", Array(font.prefix(font.count / 2)), .damaged),
            ("collection.ttf", Array("ttcf".utf8) + [0, 1, 0, 0, 0, 0, 0, 2], .collection),
        ]
        let dir = try sandbox(Dictionary(uniqueKeysWithValues: cases.map { ($0.name, $0.bytes) }))
        defer { try? FileManager.default.removeItem(at: dir) }

        for each in cases {
            for format in TypefaceFormat.allCases {
                #expect(throws: each.failure, "\(each.name) to \(format)") {
                    _ = try TypefaceConverter.convert(dir.appendingPathComponent(each.name), to: format, outputDirectory: nil)
                }
            }
        }
        #expect(try names(in: dir) == cases.map(\.name).sorted())
    }

    // MARK: - Systems that cannot open WOFF2 safely

    @Test("Each generation of macOS has its own first safe version", arguments: [
        ("14.8.10", false), ("15.8.2", false), ("15.8.3", true), ("15.9.0", true), ("16.0.0", false),
        ("26.7.1", false), ("26.7.2", false), ("26.7.3", true), ("26.8.0", true),
        ("27.1.9", false), ("27.2.0", false), ("27.2.1", true), ("27.3.1", true), ("28.0.0", true),
    ])
    func safeSystems(version: String, isSafe: Bool) {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        let system = OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2])
        #expect(WOFF2Reading.isSafe(on: system) == isSafe)
    }

    @Test("Where WOFF2 is not safe, a file is turned away unopened, whatever it is called")
    func unsafeSystem() throws {
        let woff2 = try TypefaceConverter.encode(try TypefaceConverter.read(FontSamples.trueType).font, as: .woff2)
        let junk = Array("wOF2".utf8) + [UInt8](repeating: 0xA5, count: 200)
        let files = ["a.woff2": woff2, "misnamed.ttf": woff2, "junk.woff2": junk]
        let dir = try sandbox(files)
        defer { try? FileManager.default.removeItem(at: dir) }

        for name in files.keys {
            for format in TypefaceFormat.allCases {
                #expect(throws: TypefaceFailure.systemNeedsUpdate, "\(name) to \(format)") {
                    _ = try TypefaceConverter.convert(
                        dir.appendingPathComponent(name), to: format, outputDirectory: nil, readsWOFF2: false
                    )
                }
            }
        }
        // Only opening it would tell that this one is broken.
        #expect(throws: TypefaceFailure.damaged) {
            _ = try TypefaceConverter.read(dir.appendingPathComponent("junk.woff2"), readsWOFF2: true)
        }
        #expect(try names(in: dir) == files.keys.sorted())
    }

    @Test("Where WOFF2 is not safe to open, it can still be made, byte for byte the same")
    func writingOnUnsafeSystem() throws {
        let woff = try TypefaceConverter.encode(try TypefaceConverter.read(FontSamples.cubic).font, as: .woff)
        let dir = try sandbox(["a.ttf": try FontSamples.bytes(FontSamples.trueType), "b.woff": woff])
        let outputs = try [sandbox([:]), sandbox([:])]
        defer { for each in outputs + [dir] { try? FileManager.default.removeItem(at: each) } }

        for (readsWOFF2, output) in zip([true, false], outputs) {
            for name in ["a.ttf", "b.woff"] {
                _ = try TypefaceConverter.convert(
                    dir.appendingPathComponent(name), to: .woff2, outputDirectory: output, readsWOFF2: readsWOFF2
                )
            }
        }
        for name in ["a.woff2", "b.woff2"] {
            let made = try outputs.map { try FontSamples.bytes($0.appendingPathComponent(name)) }
            #expect(made[0] == made[1])
            #expect(made[1].count > 1000)
        }
    }

    @Test("What is left out when files are added is counted by reason", arguments: [true, false])
    @MainActor
    func addingFiles(readsWOFF2: Bool) async throws {
        let dir = try sandbox([
            "a.ttf": [1], "b.woff2": [1], "C.WOFF2": [1], "d.ttc": [1], "e.woff": [1], "notes.txt": [1],
        ])
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = TypefaceViewModel(readsWOFF2: readsWOFF2)
        await model.addFiles(urls: [dir]).value

        #expect(model.items.map(\.fileName) == (readsWOFF2 ? ["a.ttf", "b.woff2", "C.WOFF2", "e.woff"] : ["a.ttf", "e.woff"]))
        #expect(model.rejectedWOFF2Count == (readsWOFF2 ? 0 : 2))
        #expect(model.rejectedCollectionCount == 1)
        #expect(model.showRejectionNotice)

        await model.addFiles(urls: [dir.appendingPathComponent("a.ttf")]).value
        #expect(!model.showRejectionNotice)
        #expect(!model.isLoadingFiles)
    }

    @Test("Stopping halfway leaves nothing behind")
    func cancelling() async throws {
        let font = try TypefaceConverter.read(FontSamples.trueType).font
        let files = ["a.ttf": font.sfnt(), "b.woff": try TypefaceConverter.encode(font, as: .woff)]
        let dir = try sandbox(files)
        defer { try? FileManager.default.removeItem(at: dir) }

        for (name, format) in [("a.ttf", TypefaceFormat.woff2), ("a.ttf", .woff), ("b.woff", .desktop)] {
            let source = dir.appendingPathComponent(name)
            let work = Task.detached { () -> TypefaceFailure? in
                while !Task.isCancelled { await Task.yield() }
                do {
                    _ = try TypefaceConverter.convert(source, to: format, outputDirectory: nil)
                    return nil
                } catch {
                    return error as? TypefaceFailure
                }
            }
            work.cancel()
            #expect(await work.value == .cancelled)
        }
        #expect(try names(in: dir) == ["a.ttf", "b.woff"])
        #expect(leftovers().isEmpty)
    }

    @Test("A batch makes one file per font and format, and counts the rest")
    @MainActor
    func batch() async throws {
        let woff = try TypefaceConverter.encode(try TypefaceConverter.read(FontSamples.cubic).font, as: .woff)
        let dir = try sandbox([
            "a.ttf": try FontSamples.bytes(FontSamples.trueType), "b.otf": try FontSamples.bytes(FontSamples.cubic),
            "c.woff": woff, "broken.ttf": [0, 1, 0, 0, 0, 9], "notes.txt": [1],
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = FileDiscovery.discover(at: [dir]) { TypefaceItem(url: $0) }
        #expect(items.count == 4, "the text file is not taken")

        let service = TypefaceBatchService()
        await service.startBatch(items: items, settings: TypefaceSettings(formats: [.woff2, .woff]))

        #expect(try names(in: dir) == [
            "a.ttf", "a.woff", "a.woff2", "b.otf", "b.woff", "b.woff2", "broken.ttf", "c.woff", "c.woff2", "notes.txt",
        ])
        #expect(service.completedCount == 5)
        #expect(service.alreadyInFormatCount == 1)
        #expect(service.failedTasks.map(\.item.fileName) == ["broken.ttf", "broken.ttf"])
        #expect(service.overallProgress == 1)
        #expect(!service.isProcessing)
    }

    @Test("Every failure has a message")
    func messages() {
        let failures: [TypefaceFailure] = [
            .notAFont, .damaged, .collection, .systemNeedsUpdate, .tooLarge, .cannotEncode, .verificationFailed, .cancelled,
            .underlying("EPERM"),
        ]
        for failure in failures { #expect(!failure.userMessage.isEmpty, "\(failure)") }
    }
}
