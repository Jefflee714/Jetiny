import Foundation

/// Structured processing failure.
///
/// Deliberately contains no human-readable text — the service layer throws these
/// cases and the presentation layer translates them (see `ProcessingFailure+Localized`).
/// This keeps services language-agnostic and testable by asserting on cases
/// rather than comparing strings.
enum ProcessingFailure: Error, Equatable, Sendable {
    // MARK: Image
    case cannotReadImage
    case cannotDecodeImage
    case cannotCreateImageOutput
    case cannotWriteImage
    case unsupportedOutputFormat
    case webpEncodingFailed(detail: String)
    /// Longer or wider than the WebP format can describe.
    case tooLargeForWebP
    /// The image is smaller than every icon size asked for.
    case noIconSizeFits
    /// An image watermark is wanted, but no picture was chosen or it cannot be opened.
    case watermarkImageUnreadable

    // MARK: SVG
    /// It refers to images, fonts or styles that are not in the file itself.
    case svgNeedsOtherFiles
    case svgIsBlank
    case outputTooLarge

    // MARK: Video
    case cannotLoadVideo
    case cannotCreateVideoOutput
    case cannotWriteVideo
    case noFramesExtracted

    // MARK: Shared
    case outputDirectoryNotWritable
    case cloudFileNotDownloaded

    /// An error from the system or a dependency that we cannot restructure.
    /// The payload is already localized by its originator (Foundation, AVFoundation, …).
    case underlying(String)
}
