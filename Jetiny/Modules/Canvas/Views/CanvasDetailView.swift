import AppKit
import SwiftUI

struct CanvasDetailView: View {
    @Environment(CanvasViewModel.self) private var appVM
    @Environment(\.locale) private var locale

    /// Height given to the single preview. The grid takes whatever is left.
    @State private var previewHeight: CGFloat = 320

    var body: some View {
        if appVM.items.isEmpty {
            ContentUnavailableView {
                Label("尚未加入圖片", systemImage: "square.on.square.dashed")
            } description: {
                Text("拖放圖片到左側，每張都會依同一組規則放進同樣大小的版面")
            }
        } else {
            GeometryReader { proxy in
                if proxy.size.width >= sideBySideMinWidth {
                    sideBySide
                } else {
                    stacked
                }
            }
            // One place recomputes on a rule change. The panel is full of steppers
            // and sliders; both regenerators debounce, the grid harder.
            .onChange(of: appVM.settings) { _, _ in
                appVM.regeneratePreview()
                appVM.regenerateGrid()
            }
            // Adding or removing images changes the set, not the rules, so the
            // single preview does not need redoing — the grid does.
            //
            // Watches the *identities*, not the items. Comparing whole items would
            // also fire on every per-image override edit, rebuilding all two
            // hundred tiles to reflect a change to one; those go through
            // `regenerateThumbnail(for:)` instead.
            .onChange(of: appVM.items.map(\.id)) { _, _ in
                appVM.regenerateGrid()
            }
            .task {
                // First appearance: the selection may already have been made while
                // the detail side was showing the empty state.
                appVM.regeneratePreview()
                appVM.regenerateGrid()
            }
        }
    }

    // MARK: - Layouts

    /// Fixed width for the rules. Fixed rather than proportional so that every
    /// extra pixel of window width goes to the left side, which is the part that
    /// can use it.
    ///
    /// Chinese labels are short enough for a narrow column. Other languages get
    /// what English needs: the controls in there do not shrink, so in a column
    /// that is too narrow they stick out of it on both sides.
    private var rulesColumnWidth: CGFloat { hasCompactLabels ? 340 : 490 }

    /// Narrowest the left side can get before the grid stops fitting a sensible
    /// number of tiles per row, or its header stops fitting on one line.
    private var contentColumnMinWidth: CGFloat { hasCompactLabels ? 340 : 550 }

    private var hasCompactLabels: Bool { locale.language.languageCode == .chinese }

    /// Floors for the two panes, so neither can be dragged out of existence.
    private static let minPreviewHeight: CGFloat = 160
    private static let minGridHeight: CGFloat = 150

    /// Reserved for the divider. Generous on purpose — the whole complaint was
    /// that everything felt cramped, and a splitter needs air around it to read
    /// as a thing you can grab.
    private static let handleHeight: CGFloat = 34

    /// Below this the two columns would squeeze each other and the rules would
    /// start truncating, so the layout falls back to stacking. Derived from what
    /// the two columns actually need rather than picked by eye.
    private var sideBySideMinWidth: CGFloat {
        contentColumnMinWidth + 20 + rulesColumnWidth + 40
    }

    /// The one image and the whole set, with a labelled draggable divider.
    ///
    /// How much room each deserves depends on what the user is doing right now —
    /// tuning one logo wants a big preview, checking evenness across thirty wants
    /// the wall. Neither answer is right often enough to hard-code.
    ///
    /// Hand-rolled rather than `VSplitView`: that draws a hairline, which is
    /// invisible to anyone who does not already know a splitter is there. A
    /// control nobody discovers is the same as no control.
    @ViewBuilder
    private var previewAndGrid: some View {
        if appVM.showPreview {
            GeometryReader { proxy in
                let ceiling = max(
                    Self.minPreviewHeight,
                    proxy.size.height - Self.minGridHeight - Self.handleHeight
                )
                VStack(spacing: 0) {
                    CanvasPreviewView()
                        .frame(height: min(max(previewHeight, Self.minPreviewHeight), ceiling))

                    CanvasSplitHandle(
                        height: $previewHeight,
                        range: Self.minPreviewHeight...ceiling
                    )
                    .frame(height: Self.handleHeight)

                    CanvasGridView()
                        .frame(maxHeight: .infinity)
                }
            }
        } else {
            CanvasGridView()
        }
    }

    @ViewBuilder
    private var notice: some View {
        if appVM.opaqueSourceCount > 0 {
            OpaqueSourceNotice(count: appVM.opaqueSourceCount)
        }
    }

    /// Preview pinned, rules scrolling beside it.
    ///
    /// The preview is what every control in the panel is judged against, so it
    /// must not move when the panel scrolls. Two independent scroll positions is
    /// the point, not an accident: one `ScrollView` around both is what forced
    /// the scroll-down-scroll-back-up loop.
    private var sideBySide: some View {
        VStack(spacing: 16) {
            notice

            HStack(alignment: .top, spacing: 20) {
                // Left side takes the slack, because the grid is what benefits
                // from extra width — one more column per widening.
                previewAndGrid
                    .frame(maxWidth: .infinity)

                ScrollView {
                    CanvasSettingsPanel()
                        // Keeps the group boxes clear of the overlay scroller.
                        .padding(.trailing, 4)
                }
                .frame(width: rulesColumnWidth)
            }
        }
        .padding(20)
    }

    /// Narrow windows: the original single-column arrangement.
    private var stacked: some View {
        ScrollView {
            VStack(spacing: 20) {
                notice
                if appVM.showPreview {
                    // Explicit height: inside a `ScrollView` the preview has no
                    // available height to fill, so it needs to be told one.
                    CanvasPreviewView()
                        .frame(height: 380)
                }
                CanvasGridView()
                    .frame(minHeight: 260)
                CanvasSettingsPanel()
            }
            .padding(20)
        }
    }
}

// MARK: - Split handle

/// The divider between the preview and the grid, drawn so it announces itself.
///
/// Rules on both sides of a label, with real space above and below. The point is
/// discoverability: the previous hairline worked identically but nobody would
/// ever find it, and an undiscovered control is not a feature.
private struct CanvasSplitHandle: View {
    @Binding var height: CGFloat
    let range: ClosedRange<CGFloat>

    /// Height when the drag began. Dragging from the live value would compound
    /// each frame's translation onto the previous frame's result and run away.
    @State private var heightAtDragStart: CGFloat?
    @State private var isHighlighted = false

    var body: some View {
        HStack(spacing: 10) {
            rule
            Label("拖曳調整版面比例", systemImage: "arrow.up.and.down")
                .font(.caption2)
                .foregroundStyle(isHighlighted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .fixedSize()
            rule
        }
        .padding(.vertical, 11)
        // The whole strip is the target, not just the pixels that got painted.
        .contentShape(Rectangle())
        .onHover { hovering in
            isHighlighted = hovering
            // `set()` rather than push/pop: an unbalanced cursor stack leaves the
            // resize cursor stuck over the entire window.
            (hovering ? NSCursor.resizeUpDown : NSCursor.arrow).set()
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let base = heightAtDragStart ?? height
                    if heightAtDragStart == nil { heightAtDragStart = base }
                    height = min(max(base + drag.translation.height, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in heightAtDragStart = nil }
        )
        .animation(.easeOut(duration: 0.12), value: isHighlighted)
    }

    private var rule: some View {
        Rectangle()
            .fill(Color.secondary.opacity(isHighlighted ? 0.5 : 0.25))
            .frame(height: 1)
    }
}

/// Sources with no alpha channel, surfaced before the batch rather than after.
///
/// Automatic background removal is deliberately not offered: threshold fills
/// leave fringes on antialiased edges and fail outright on gradients. Sizing
/// still comes out consistent, because near-white trimming finds the artwork —
/// what is missing is the transparency.
private struct OpaqueSourceNotice: View {
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("有 \(count) 張圖沒有透明背景")
                    .font(.callout)
                Text("這些會輸出成白底方塊。尺寸仍然會統一，但不是去背圖。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.orange.opacity(0.1))
        }
    }
}
