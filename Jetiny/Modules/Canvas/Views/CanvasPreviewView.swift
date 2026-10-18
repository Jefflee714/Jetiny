import SwiftUI

/// The selected image, composed exactly as it will be written.
///
/// Not an approximation of the output: the same `CanvasRenderer` call produces
/// both, minus the encode and the write. A preview drawn by a second, simpler
/// code path would be free to disagree with the files — about the one thing the
/// user is judging by eye.
struct CanvasPreviewView: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        GroupBox("預覽") {
            VStack(spacing: 12) {
                // Fills whatever the split gives it, rather than a fixed square.
                // A fixed size meant the only way to get a bigger preview was to
                // resize the whole window.
                //
                // `aspectRatio` rather than a `GeometryReader` that measures and
                // then sets a frame: that is two layout passes, so the canvas
                // lands one frame behind the divider and the drag visibly judders.
                canvas
                    .aspectRatio(canvasAspect, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 100)

                if let placement = appVM.previewPlacement {
                    MarginReadout(placement: placement)
                }

                if let failure = appVM.previewFailure {
                    Label(failure.userMessage, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(8)
        }
    }

    /// The real output proportions.
    ///
    /// These were once hard-coded square, which made every non-square canvas a
    /// lie: set 1600×900 and the preview still showed a square, so the only thing
    /// that appeared to react was the artwork inside it.
    private var canvasAspect: CGFloat {
        let output = appVM.settings.outputSize
        guard output.width > 0, output.height > 0 else { return 1 }
        return output.width / output.height
    }

    @ViewBuilder
    private var canvas: some View {
        ZStack {
            CanvasCheckerboard(square: 8)

            if let image = appVM.previewImage {
                Image(nsImage: NSImage(cgImage: image))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }

            if appVM.showPaddingGuide {
                PaddingGuide(
                    canvas: appVM.settings.outputSize,
                    safeBox: CanvasLayout.safeBox(
                        in: appVM.settings.outputSize,
                        padding: appVM.settings.outputPadding
                    ),
                    color: appVM.paddingGuideColor
                )
            }

            if appVM.isPreviewing {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .overlay {
            Rectangle()
                .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 1)
        }
    }
}

// MARK: - Padding guide

/// The padding ring, hatched over the preview.
///
/// Preview-only — never composited into an output file. It exists because
/// padding was a number in a field with no visible consequence: you could see
/// that the logo moved, but not where it was *allowed* to reach, which is the
/// thing the number actually controls.
///
/// The safe box comes from `CanvasLayout.safeBox` — the same function the
/// renderer uses — so the guide cannot drift away from what gets written.
private struct PaddingGuide: View {
    let canvas: CGSize
    let safeBox: CGRect
    let color: Color

    var body: some View {
        Canvas { context, size in
            let scaleX = size.width / max(canvas.width, 1)
            let scaleY = size.height / max(canvas.height, 1)
            let safe = CGRect(
                x: safeBox.minX * scaleX,
                y: safeBox.minY * scaleY,
                width: safeBox.width * scaleX,
                height: safeBox.height * scaleY
            )
            let outer = CGRect(origin: .zero, size: size)

            context.drawLayer { layer in
                // Even-odd fill of canvas-plus-safe-box leaves exactly the ring.
                var ring = Path(outer)
                ring.addRect(safe)
                layer.clip(to: ring, style: FillStyle(eoFill: true))

                layer.fill(Path(outer), with: .color(color.opacity(0.18)))

                var stripes = Path()
                let spacing: CGFloat = 7
                var x = -size.height
                while x <= size.width {
                    stripes.move(to: CGPoint(x: x, y: size.height))
                    stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += spacing
                }
                layer.stroke(stripes, with: .color(color.opacity(0.5)), lineWidth: 2)
            }

            // The boundary itself, outside the clip so it reads as a hard edge.
            context.stroke(
                Path(safe),
                with: .color(color.opacity(0.9)),
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Margins

/// The four resulting margins, as a readout. They are **results**: padding drives
/// the scale, alignment drives the position, and these fall out of both. Four
/// independently settable margins would over-determine a fixed canvas.
private struct MarginReadout: View {
    let placement: CanvasLayout.Placement

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 16) {
                value("上", placement.margins.top)
                value("下", placement.margins.bottom)
                value("左", placement.margins.left)
                value("右", placement.margins.right)
            }

            HStack(spacing: 6) {
                Text("縮放 \(String(format: "%.2f", placement.scale))×")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if placement.scale > 2 {
                    Text("放大超過 2 倍，邊緣會變糊")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func value(_ label: LocalizedStringKey, _ pixels: Double) -> some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            // Verbatim: a bare pixel count is not a translatable string, and as a
            // `Text` key it would land in the shared catalog as "%lld".
            Text(verbatim: "\(Int(pixels.rounded()))")
                .font(.system(.caption, design: .monospaced))
        }
    }
}
