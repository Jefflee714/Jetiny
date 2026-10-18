import Foundation

/// What can go wrong placing one image on a canvas.
///
/// Structured cases rather than strings: a service that builds its own
/// human-readable text cannot be asserted on, cannot be translated, and ends up
/// showing one language to users of another. This app has been through that
/// once already.
///
/// The user-facing wording is deliberately not here yet — it arrives with the
/// views, so that untranslated keys do not sit in the shared string catalog
/// while there is no screen to show them on.
enum CanvasFailure: Error, Equatable {

    /// The file could not be decoded at all.
    case cannotReadImage

    /// Every pixel read as background. A blank file, or white artwork on white —
    /// either way, emitting an empty canvas would be worse than failing.
    case noArtworkFound

    case cannotCreateContext
    case cannotEncodeImage
    case cannotWriteFile
    case outputDirectoryNotWritable

    /// An error from the system or a dependency, already localized by whoever
    /// produced it. Passed through rather than re-translated.
    case underlying(String)

    /// Keep our own cases intact; wrap anything else.
    static func wrapping(_ error: Error) -> CanvasFailure {
        if let failure = error as? CanvasFailure { return failure }
        return .underlying(error.localizedDescription)
    }
}
