import Foundation

/// The containers a font can be converted to.
enum TypefaceFormat: String, CaseIterable, Identifiable, Sendable {
    case woff2
    case woff
    /// Back to a font that can be installed. Whether that is a TTF or an OTF is
    /// decided by the outlines inside, which are not converted.
    case desktop

    var id: String { rawValue }

    func fileExtension(for font: FontTables) -> String {
        switch self {
        case .woff2:   "woff2"
        case .woff:    "woff"
        case .desktop: font.hasCubicOutlines ? "otf" : "ttf"
        }
    }

    /// Format names are the same in every language.
    var name: String {
        switch self {
        case .woff2:   "WOFF2"
        case .woff:    "WOFF"
        case .desktop: "TTF / OTF"
        }
    }
}

struct TypefaceSettings: Equatable, Sendable {
    var formats: Set<TypefaceFormat> = [.woff2]

    /// `nil` writes beside each source.
    var outputDirectoryURL: URL?

    /// In a fixed order, so that the results are listed the same way every time.
    var orderedFormats: [TypefaceFormat] {
        TypefaceFormat.allCases.filter(formats.contains)
    }
}
