import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Text and image watermarks, including the live preview.
///
/// Owns the preview task so it can be cancelled when the section disappears —
/// generating a preview decodes the source image and must not outlive the view.
struct WatermarkSettingsSection: View {
    @Environment(CompressionViewModel.self) private var appVM
    @State private var watermarkPreviewImage: NSImage?
    @State private var watermarkPreviewTask: Task<Void, Never>?
    @State private var isGeneratingPreview = false

    var body: some View {
        @Bindable var vm = appVM

        // Watermark settings (only when images are present)
        if appVM.hasImages {
        GroupBox("浮水印設定") {
            HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 14) {
                // Mode picker
                HStack {
                    Text("浮水印")
                        .settingsLabel()
                    Picker("", selection: $vm.settings.watermark.mode) {
                        ForEach(WatermarkMode.allCases) { mode in
                            Text(mode.localizedName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if appVM.settings.watermark.mode != .none {

                    // --- Text-specific controls ---
                    if appVM.settings.watermark.mode == .text {
                        // Text input
                        HStack {
                            Text("文字")
                                .settingsLabel()
                            TextField("浮水印文字", text: $vm.settings.watermark.textSettings.text)
                                .textFieldStyle(.roundedBorder)
                        }

                        // Font family
                        HStack {
                            Text("字體")
                                .settingsLabel()
                            Picker("", selection: $vm.settings.watermark.textSettings.fontName) {
                                ForEach(Self.commonFontNames, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                            }
                            .labelsHidden()
                        }

                        // Font size
                        HStack {
                            Text("字體大小")
                                .settingsLabel()
                            Slider(value: $vm.settings.watermark.textSettings.fontSize, in: 12...200, step: 1)
                            Text("\(Int(appVM.settings.watermark.textSettings.fontSize))")
                                .frame(width: 40, alignment: .trailing)
                                .monospacedDigit()
                        }

                        // Font weight
                        HStack {
                            Text("粗細")
                                .settingsLabel()
                            Slider(value: $vm.settings.watermark.textSettings.fontWeight, in: -1...1, step: 0.1)
                            let w = appVM.settings.watermark.textSettings.fontWeight
                            Text(w < -0.3 ? LocalizedStringKey("細") : w > 0.3 ? LocalizedStringKey("粗") : LocalizedStringKey("標準"))
                                .frame(width: 40, alignment: .trailing)
                                .foregroundStyle(.secondary)
                        }

                        // Color
                        HStack {
                            Text("顏色")
                                .settingsLabel()
                            ColorPicker("", selection: watermarkColorBinding)
                                .labelsHidden()
                        }

                        // Shadow
                        HStack {
                            Text("陰影")
                                .settingsLabel()
                            Toggle("啟用文字陰影", isOn: $vm.settings.watermark.textSettings.shadowEnabled)
                                .toggleStyle(.checkbox)
                        }
                    }

                    // --- Image-specific controls ---
                    if appVM.settings.watermark.mode == .image {
                        // Image file picker
                        HStack {
                            Text("圖片")
                                .settingsLabel()
                            if let url = appVM.settings.watermark.imageSettings.imageURL {
                                Text(url.lastPathComponent)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                                Button("清除") {
                                    appVM.settings.watermark.imageSettings.imageURL = nil
                                }
                                .font(.caption)
                            } else {
                                Text("未選擇")
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button("選擇...") {
                                selectWatermarkImage()
                            }
                        }

                        // Size
                        HStack {
                            Text("大小")
                                .settingsLabel()
                            Slider(value: $vm.settings.watermark.imageSettings.sizePercent, in: 1...80, step: 1)
                            Text("\(Int(appVM.settings.watermark.imageSettings.sizePercent))%")
                                .frame(width: 40, alignment: .trailing)
                                .monospacedDigit()
                        }
                    }

                    // --- Shared controls ---
                    // Opacity
                    HStack {
                        Text("透明度")
                            .settingsLabel()
                        Slider(value: $vm.settings.watermark.opacity, in: 0...100, step: 1)
                        Text("\(Int(appVM.settings.watermark.opacity))%")
                            .frame(width: 40, alignment: .trailing)
                            .monospacedDigit()
                    }

                    // Rotation
                    HStack {
                        Text("旋轉")
                            .settingsLabel()
                        Slider(value: $vm.settings.watermark.rotation, in: -180...180, step: 1)
                        Text("\(Int(appVM.settings.watermark.rotation))°")
                            .frame(width: 40, alignment: .trailing)
                            .monospacedDigit()
                    }

                    // Tile toggle
                    HStack {
                        Text("平鋪")
                            .settingsLabel()
                        Toggle("重複鋪滿整張圖片", isOn: $vm.settings.watermark.tileEnabled)
                            .toggleStyle(.checkbox)
                    }

                    // Tile spacing (only when tiling)
                    if appVM.settings.watermark.tileEnabled {
                        HStack {
                            Text("間距")
                                .settingsLabel()
                            Slider(value: $vm.settings.watermark.tileSpacingPercent, in: 5...50, step: 1)
                            Text("\(Int(appVM.settings.watermark.tileSpacingPercent))%")
                                .frame(width: 40, alignment: .trailing)
                                .monospacedDigit()
                        }
                    }

                    // Margin (single mode only)
                    if !appVM.settings.watermark.tileEnabled {
                        HStack {
                            Text("邊距")
                                .settingsLabel()
                            Slider(value: $vm.settings.watermark.marginPercent, in: 0...20, step: 0.5)
                            Text("\(String(format: "%.1f", appVM.settings.watermark.marginPercent))%")
                                .frame(width: 50, alignment: .trailing)
                                .monospacedDigit()
                        }

                        // Position (3x3 anchor grid, single mode only)
                        HStack(alignment: .top) {
                            Text("位置")
                                .settingsLabel()
                            AnchorGridView(selectedAnchor: $vm.settings.watermark.anchor)
                        }
                    }
                }
            }

            // Watermark preview (right side)
            if appVM.settings.watermark.mode != .none {
                Divider()
                VStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Text("預覽")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if isGeneratingPreview {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                    if let watermarkPreviewImage {
                        Image(nsImage: watermarkPreviewImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 300)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.secondary.opacity(0.08))
                            .frame(minHeight: 120)
                            .overlay {
                                if isGeneratingPreview {
                                    ProgressView()
                                } else {
                                    Text("無圖片可預覽")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                    }
                }
                .frame(minWidth: 180, maxWidth: 280)
            }
            }
            .padding(8)
        }
        .onChange(of: appVM.settings.watermark) { _, _ in
            generateWatermarkPreview()
        }
        .task {
            generateWatermarkPreview()
        }
        .onDisappear {
            watermarkPreviewTask?.cancel()
            watermarkPreviewTask = nil
        }
        }
    }

    // MARK: - Watermark Helpers

    private static let commonFontNames: [String] = [
        "Helvetica Neue", "Helvetica", "Arial", "Avenir", "Avenir Next",
        "Futura", "Georgia", "Gill Sans", "Menlo", "Monaco",
        "Optima", "Palatino", "Times New Roman", "Verdana"
    ]

    private var watermarkColorBinding: Binding<Color> {
        Binding(
            get: {
                let c = appVM.settings.watermark.textSettings.color
                return Color(red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
            },
            set: { newColor in
                if let components = NSColor(newColor).usingColorSpace(.sRGB) {
                    appVM.settings.watermark.textSettings.color = WatermarkColor(
                        red: Double(components.redComponent),
                        green: Double(components.greenComponent),
                        blue: Double(components.blueComponent),
                        alpha: Double(components.alphaComponent)
                    )
                }
            }
        )
    }

    private func selectWatermarkImage() {
        guard let url = FileImporter.pickSingleFile(
            allowedContentTypes: [.png, .jpeg, .tiff, .heic, .webP],
            message: L("選擇浮水印圖片")
        ) else { return }
        appVM.settings.watermark.imageSettings.imageURL = url
    }

    // MARK: - Watermark Preview

    private var previewItemURL: URL? {
        appVM.mediaItems.first(where: { $0.mediaType == .image })?.url
    }

    private func generateWatermarkPreview() {
        watermarkPreviewTask?.cancel()
        watermarkPreviewTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }

            guard appVM.settings.watermark.mode != .none,
                  let url = previewItemURL else {
                watermarkPreviewImage = nil
                isGeneratingPreview = false
                return
            }

            isGeneratingPreview = true

            let settings = appVM.settings.watermark
            let result: NSImage? = await Task.detached(priority: .medium) {
                guard let thumbnail = await MediaThumbnail.load(from: url, maxPixelSize: 400) else {
                    return nil
                }
                // Without a picture to put on it yet, the image is shown as it is.
                let watermarked = try? WatermarkService.applyWatermark(to: thumbnail, settings: settings)
                return NSImage(cgImage: watermarked ?? thumbnail)
            }.value

            if !Task.isCancelled {
                watermarkPreviewImage = result
                isGeneratingPreview = false
            }
        }
    }
}

// MARK: - Anchor Grid View

private struct AnchorGridView: View {
    @Binding var selectedAnchor: WatermarkAnchor

    var body: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { col in
                        let anchor = WatermarkAnchor.allCases.first { $0.row == row && $0.column == col }!
                        Circle()
                            .fill(selectedAnchor == anchor ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 16, height: 16)
                            .onHover { hovering in
                                if hovering {
                                    NSCursor.pointingHand.push()
                                } else {
                                    NSCursor.pop()
                                }
                            }
                            .onTapGesture { selectedAnchor = anchor }
                    }
                }
            }
        }
        .frame(width: 60, height: 60)
    }
}
