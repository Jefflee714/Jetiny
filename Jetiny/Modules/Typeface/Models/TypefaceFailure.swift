import Foundation

/// What can go wrong converting one font.
///
/// Structured cases, no wording: the translation lives in
/// `TypefaceFailure+Localized`.
enum TypefaceFailure: Error, Equatable {

    /// The content is not a font in any format handled here, whatever the file
    /// name says.
    case notAFont

    /// It starts like a font, but parts are missing or contradict each other.
    case damaged

    /// One file holding several fonts (TTC, OTC).
    case collection

    /// A WOFF2 file, on a version of macOS where opening one is not safe.
    case systemNeedsUpdate

    case tooLarge

    case cannotEncode

    /// The finished file did not read back as the same font. It is not kept.
    case verificationFailed

    case cancelled

    /// An error from the system, already localized by whoever produced it.
    case underlying(String)

    static func wrapping(_ error: Error) -> TypefaceFailure {
        if let failure = error as? TypefaceFailure { return failure }
        return .underlying(error.localizedDescription)
    }
}
