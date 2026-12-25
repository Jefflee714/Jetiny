import Foundation
import UniformTypeIdentifiers

extension URL {
    var mediaType: MediaType? {
        guard let utType = UTType(filenameExtension: pathExtension) else { return nil }

        if FileService.supportedImageTypes.contains(where: { utType.conforms(to: $0) }) {
            return .image
        }
        if FileService.supportedVideoTypes.contains(where: { utType.conforms(to: $0) }) {
            return .video
        }
        return nil
    }

    /// SVG needs its own way in: ImageIO, which reads every other image, cannot open it.
    var isSVG: Bool {
        UTType(filenameExtension: pathExtension)?.conforms(to: .svg) ?? false
    }

    var isMediaFile: Bool {
        mediaType != nil
    }
}
