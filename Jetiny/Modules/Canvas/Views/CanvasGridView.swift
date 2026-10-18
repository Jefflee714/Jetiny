import SwiftUI

/// Every queued image, composed by the current rules, side by side.
///
/// The single preview answers "is this one right?". This answers the question
/// the tool actually exists for — "do these look like a set?" — and that one is
/// unanswerable one image at a time. A logo that comes out 8% smaller than its
/// neighbours looks completely fine on its own; it only shows up in a row.
///
/// Composed from the same `CanvasRenderer` as the output, at thumbnail scale.
struct CanvasGridView: View {
    @Environment(CanvasViewModel.self) private var appVM

    /// Tile edge. Big enough to judge relative sizing, small enough that a set
    /// of thirty is one screenful.
    @State private var tileSide: CGFloat = 110

    var body: some View {
        @Bindable var vm = appVM

        VStack(alignment: .leading, spacing: 8) {
            header

            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: tileSide), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(appVM.items) { item in
                        CanvasGridTile(
                            item: item,
                            image: appVM.gridImages[item.id],
                            hasFailed: appVM.gridFailedIDs.contains(item.id),
                            background: appVM.gridBackground,
                            side: tileSide,
                            isSelected: item.id == appVM.selectedItemID
                        )
                        .onTapGesture { appVM.selectedItemID = item.id }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var header: some View {
        @Bindable var vm = appVM

        return HStack(spacing: 12) {
            Text("全部結果")
                .font(.headline)

            if appVM.isBuildingGrid {
                ProgressView().controlSize(.small)
            }

            Spacer()

            // The backdrop switch belongs here rather than in the rules panel:
            // it changes nothing about the output, only about what you can see.
            Picker("", selection: $vm.gridBackground) {
                ForEach(CanvasGridBackground.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Slider(value: $tileSide, in: 70...200)
                .frame(width: 90)
                .help(Text("縮圖大小"))
        }
    }
}

// MARK: - Tile

private struct CanvasGridTile: View {
    let item: CanvasItem
    let image: CGImage?
    let hasFailed: Bool
    let background: CanvasGridBackground
    let side: CGFloat
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let fill = background.fill {
                    Rectangle().fill(fill)
                } else {
                    CanvasCheckerboard(square: 5)
                }

                if let image {
                    Image(nsImage: NSImage(cgImage: image))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else if hasFailed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                        lineWidth: isSelected ? 2 : 1
                    )
            }
            // Without this an overridden image is indistinguishable from one
            // still following the rules, and the next global change appears to
            // skip it for no visible reason.
            .overlay(alignment: .topTrailing) {
                if item.override.isModified {
                    Image(systemName: "pencil.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(.background))
                        .padding(3)
                }
            }

            Text(item.fileName)
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(width: side)
        }
    }
}
