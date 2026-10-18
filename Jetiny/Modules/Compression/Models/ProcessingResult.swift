import Foundation

/// How much of a source animation actually made it into the produced file.
///
/// Video-to-GIF has two limits that stop it early — a frame ceiling, and a
/// memory guard that breaks out of the loop — and both of them used to end the
/// same way as a complete conversion: finalize, move into place, report success.
/// A GIF holding the first third of a video is indistinguishable from a correct
/// one until someone plays it, which may be long after the source was deleted.
///
/// Reporting the two numbers rather than a bare `wasTruncated` flag means the
/// UI can say how much is missing, and means a third cause of dropped frames
/// (individual frames failing to extract) is covered without another field.
struct FrameCoverage: Equatable, Sendable {
    /// Frames the whole source would need, before any ceiling is applied.
    let expected: Int
    /// Frames that actually reached the file.
    let produced: Int

    var isComplete: Bool { produced >= expected }
    var missing: Int { max(0, expected - produced) }
}

struct ProcessingResult: Equatable, Sendable {
    let outputURL: URL
    let originalSize: Int64
    let compressedSize: Int64

    /// Present for animations only; `nil` for stills, which have nothing to
    /// truncate.
    ///
    /// A `var` with a default rather than a `let`, deliberately: Swift drops a
    /// `let` with a default value from the memberwise initializer, which would
    /// have forced every existing construction site to start passing it.
    var frameCoverage: FrameCoverage? = nil

    var compressionRatio: Double {
        guard originalSize > 0 else { return 1.0 }
        return Double(compressedSize) / Double(originalSize)
    }

    var savedBytes: Int64 {
        originalSize - compressedSize
    }

    var savedPercentage: Double {
        (1.0 - compressionRatio) * 100.0
    }

    var formattedOriginalSize: String {
        ByteCountFormatter.string(fromByteCount: originalSize, countStyle: .file)
    }

    var formattedCompressedSize: String {
        ByteCountFormatter.string(fromByteCount: compressedSize, countStyle: .file)
    }
}
