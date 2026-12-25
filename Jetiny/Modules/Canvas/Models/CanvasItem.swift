import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One source image queued for placement on the canvas.
///
/// Built by reading the file's *properties*, never its pixels: a folder of two
/// hundred vendor logos gets scanned the moment it is dropped, and decoding them
/// all just to fill in a list would stall the window for no benefit. The pixels
/// are read once, at working resolution, when the image is previewed or rendered.
struct CanvasItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let fileName: String
    let fileSize: Int64
    let pixelWidth: Int
    let pixelHeight: Int

    /// Whether the file carries an alpha channel.
    ///
    /// A logo without one is almost always a white-background export, which this
    /// tool will place on the canvas as a white rectangle rather than as a
    /// cut-out. It is not treated as an error — trimming near-white edges still
    /// gives consistent sizing, which is most of the value — but the user is told,
    /// because receiving thirty white blocks and finding out afterwards is worse.
    /// Automatic background removal is deliberately not attempted.
    let hasAlpha: Bool

    /// This image's departure from the batch rules. `.none` means it follows them.
    var override: ItemOverride = .none

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var dimensionText: String {
        pixelWidth > 0 && pixelHeight > 0 ? "\(pixelWidth) × \(pixelHeight)" : "—"
    }

    // MARK: - Construction

    /// Build an item, or `nil` if the file is not an image this module can read.
    init?(url: URL) {
        guard Self.isSupportedImage(url) else { return nil }

        self.id = UUID()
        self.url = url
        self.fileName = url.lastPathComponent
        self.fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)

        let properties = Self.imageProperties(of: url)
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0

        // EXIF orientation 5…8 means the stored pixels are rotated a quarter turn,
        // so the displayed dimensions are the stored ones swapped. `CGImage.thumbnail`
        // applies the transform, so the list has to agree with it.
        let orientation = properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1
        let rotated = (5...8).contains(orientation)
        self.pixelWidth = rotated ? height : width
        self.pixelHeight = rotated ? width : height

        self.hasAlpha = properties?[kCGImagePropertyHasAlpha] as? Bool ?? false
    }

    /// Image types this module accepts. Anything Image I/O can decode as a still
    /// image qualifies; video files and documents do not.
    static func isSupportedImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .svg)
    }

    /// An SVG counts as an image, but Image I/O cannot open it. Recognised so that the
    /// user can be told why it is not taken.
    static func isSVG(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .svg) ?? false
    }

    private static func imageProperties(of url: URL) -> [CFString: Any]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    }

    // MARK: - Identity

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func == (lhs: CanvasItem, rhs: CanvasItem) -> Bool { lhs.id == rhs.id }
}
