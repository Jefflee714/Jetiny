import SwiftUI

/// Every size inside a finished ICO, side by side.
struct IconPreview: View {
    let images: [CGImage]

    /// Sizes above this are shown at it, so that all of them fit in the narrowest window.
    private static let maxSide: CGFloat = 96

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            ForEach(images, id: \.width) { image in
                let side = min(CGFloat(image.width), Self.maxSide)
                VStack(spacing: 4) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: side, height: side)
                    Text(verbatim: "\(image.width)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
