import Foundation
import ImageIO
import UniformTypeIdentifiers

enum OutputImageFormat: String, CaseIterable, Identifiable {
    case png = "PNG"
    case jpeg = "JPEG"
    case webp = "WebP"
    case heic = "HEIC"
    case avif = "AVIF"
    case ico = "ICO"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .webp: return "webp"
        case .heic: return "heic"
        case .avif: return "avif"
        case .ico: return "ico"
        }
    }

    /// The ImageIO type to encode with. `nil` for WebP, which ImageIO cannot write —
    /// that one goes through libwebp instead.
    var imageIOTypeIdentifier: String? {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        case .avif: return "public.avif"   // no `UTType` constant on macOS 14
        case .ico: return UTType.ico.identifier
        case .webp: return nil
        }
    }

    /// Whether this format supports transparency
    var supportsAlpha: Bool {
        switch self {
        case .png, .webp, .heic, .avif, .ico: return true
        case .jpeg: return false
        }
    }

    /// Whether this format supports lossy compression quality setting
    var supportsQuality: Bool {
        switch self {
        case .jpeg, .webp, .heic, .avif: return true
        case .png, .ico: return false
        }
    }

    /// The formats this Mac can actually write, in display order.
    ///
    /// HEIC and AVIF are encoded by the system, and which macOS release first could
    /// write AVIF is not documented. Asking ImageIO at runtime means an older system
    /// simply does not offer the option, instead of offering one that always fails.
    static let available: [OutputImageFormat] = {
        let writable = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        return allCases.filter { format in
            guard let identifier = format.imageIOTypeIdentifier else { return true }
            return writable.contains(identifier)
        }
    }()
}

enum OutputVideoFormat: String, CaseIterable, Identifiable {
    case gif = "GIF"
    case animatedWebP = "WebP"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .gif: return "gif"
        case .animatedWebP: return "webp"
        }
    }
}

enum MediaType: Sendable {
    case image
    case video
    /// A multi-frame image (animated GIF, WebP or PNG). Goes through the same
    /// animation outputs as video, keeping its own frame timing. Before this case
    /// existed such files were treated as stills and silently lost every frame
    /// after the first.
    case animation
}
