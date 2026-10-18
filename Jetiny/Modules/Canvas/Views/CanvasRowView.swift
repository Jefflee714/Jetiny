import SwiftUI

struct CanvasRowView: View {
    let item: CanvasItem
    var onRemove: (() -> Void)?

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 36, height: 36)
            .background {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.secondary.opacity(0.1))
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(item.formattedSize)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(item.dimensionText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            // Flagged, not blocked: a file without an alpha channel still lays out
            // correctly, it just arrives as a white rectangle instead of a cut-out.
            if !item.hasAlpha {
                Image(systemName: "square.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help(Text("沒有透明背景，輸出會是白底方塊"))
            }

            Button {
                onRemove?()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 0.8 : 0)
            .allowsHitTesting(isHovered)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) { isHovered = hovering }
        }
        .task {
            thumbnail = await Task.detached(priority: .low) {
                NSImage.thumbnail(from: item.url, maxPixelSize: 72)
            }.value
        }
    }
}
