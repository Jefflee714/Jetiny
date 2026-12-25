import Foundation

/// Converts one font file and writes the result.
enum TypefaceConverter {

    enum Outcome: Equatable {
        case written(TypefaceResult)
        case alreadyInFormat
    }

    /// `onProgress` gets values from 0 to 1. Cancelling the surrounding task stops
    /// the work; nothing is left behind then.
    static func convert(
        _ source: URL, to format: TypefaceFormat, outputDirectory: URL?,
        readsWOFF2: Bool = WOFF2Reading.isSafe,
        onProgress: (Double) -> Void = { _ in }
    ) throws -> Outcome {
        let (font, sourceFormat) = try read(source, readsWOFF2: readsWOFF2)
        guard sourceFormat != format else { return .alreadyInFormat }

        let bytes = try encode(font, as: format, onProgress: onProgress)
        if Task.isCancelled { throw TypefaceFailure.cancelled }

        let reservation = try OutputPath.reserve(
            for: source, format: format.fileExtension(for: font),
            outputDirectory: outputDirectory, addsSuffix: false
        )
        defer { reservation.release() }
        try write(bytes, to: reservation.url)
        return .written(TypefaceResult(outputURL: reservation.url, byteSize: Int64(bytes.count)))
    }

    // MARK: - Reading

    /// Goes by the content: a font with the wrong extension is still that font, and
    /// anything else is not one, whatever it is called.
    ///
    /// Every font from outside comes in here, which is why this is where WOFF2 is
    /// turned away. The version below also reads back what was just written.
    static func read(
        _ url: URL, readsWOFF2: Bool = WOFF2Reading.isSafe
    ) throws -> (font: FontTables, format: TypefaceFormat) {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > FontTables.maxSize {
            throw TypefaceFailure.tooLarge
        }
        let bytes = try [UInt8](Data(contentsOf: url))
        if !readsWOFF2, bytes.starts(with: "wOF2".utf8) { throw TypefaceFailure.systemNeedsUpdate }
        return try read(bytes)
    }

    static func read(_ bytes: [UInt8]) throws -> (font: FontTables, format: TypefaceFormat) {
        guard bytes.count >= 4 else { throw TypefaceFailure.notAFont }
        var reader = ByteReader(bytes)
        let font: FontTables, format: TypefaceFormat
        switch try reader.u32() {
        case FontTag("wOF2").value: (font, format) = (try FontTables(woff2: bytes), .woff2)
        case FontTag("wOFF").value: (font, format) = (try FontTables(woff: bytes), .woff)
        case FontTag("OTTO").value, FontTag("true").value, 0x0001_0000:
            (font, format) = (try FontTables(sfnt: bytes), .desktop)
        case FontTag("ttcf").value: throw TypefaceFailure.collection
        default:                    throw TypefaceFailure.notAFont
        }
        try font.requireEssentials()
        return (font, format)
    }

    // MARK: - Encoding

    /// The result is read back and compared before anyone gets to see it: a font
    /// that lost something on the way looks fine until the one character that is
    /// broken turns up on a page.
    static func encode(
        _ font: FontTables, as format: TypefaceFormat, onProgress: (Double) -> Void = { _ in }
    ) throws -> [UInt8] {
        let expected = try font.preparedForWOFF2()
        let bytes: [UInt8]
        switch format {
        case .desktop: bytes = font.sfnt()
        case .woff:    bytes = try font.woff()
        case .woff2:
            bytes = try FontTables.woff2(expected) { fraction in
                onProgress(fraction)
                return !Task.isCancelled
            }
        }
        guard let (restored, _) = try? read(bytes), try restored.preparedForWOFF2() == expected else {
            throw TypefaceFailure.verificationFailed
        }
        return bytes
    }

    // MARK: - Writing

    /// Written elsewhere first and then moved into place, so that a file under its
    /// final name is always complete. Moving never replaces an existing file.
    private static func write(_ bytes: [UInt8], to destination: URL) throws {
        let scratch = tempDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            try Data(bytes).write(to: scratch)
            try FileManager.default.moveItem(at: scratch, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw TypefaceFailure.wrapping(error)
        }
    }

    /// This module's own. Sharing one would let another module's cleanup delete
    /// these files.
    static let tempDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("JetinyTypeface", isDirectory: true)

    static func clearTempDirectory() {
        try? FileManager.default.removeItem(at: tempDirectory)
    }
}
