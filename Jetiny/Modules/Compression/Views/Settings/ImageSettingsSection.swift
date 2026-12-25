import SwiftUI

/// Output format, quality, max width, and EXIF handling.
struct ImageSettingsSection: View {
    @Environment(CompressionViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM

        // Image settings (only when images are present)
        if appVM.hasImages {
        GroupBox("圖片設定") {
            VStack(alignment: .leading, spacing: 14) {
                // Output format
                HStack {
                    Text("輸出格式")
                        .settingsLabel()
                    Picker("", selection: $vm.settings.outputImageFormat) {
                        ForEach(OutputImageFormat.available) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                // Alpha warning for JPEG
                if appVM.settings.outputImageFormat == .jpeg {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                            .font(.caption)
                        Text("JPEG 不支援透明背景，透明區域會變成白色")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Quality slider (only for lossy formats)
                if appVM.settings.outputImageFormat.supportsQuality {
                    HStack {
                        Text("品質")
                            .settingsLabel()
                        Slider(value: $vm.settings.quality, in: 1...100, step: 1)
                        Text("\(Int(appVM.settings.quality))%")
                            .frame(width: 40, alignment: .trailing)
                            .monospacedDigit()
                    }

                    // Quality 100% warning
                    if appVM.settings.quality >= 100 {
                        HStack(spacing: 4) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                            Text("品質 100% 輸出檔案可能比原圖更大")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if appVM.settings.outputImageFormat == .ico {
                    iconSizes
                } else {
                    // Max width
                    HStack {
                        Text("最大寬度")
                            .settingsLabel()
                        TextField("不限制", value: $vm.settings.maxWidth, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .onChange(of: appVM.settings.maxWidth) { _, newValue in
                                // Clamp invalid values: 0 or negative → nil (no limit)
                                if let v = newValue, v <= 0 {
                                    appVM.settings.maxWidth = nil
                                }
                            }
                        Text("px")
                            .foregroundStyle(.secondary)
                        if appVM.settings.maxWidth != nil {
                            Button("清除") {
                                appVM.settings.maxWidth = nil
                            }
                            .font(.caption)
                        }
                    }

                    if appVM.hasSVGs {
                        svgWidth
                    }
                }

                // Strip EXIF
                HStack {
                    Text("EXIF")
                        .settingsLabel()
                    Toggle("移除 EXIF 資訊（GPS、裝置等）", isOn: $vm.settings.stripEXIF)
                        .toggleStyle(.checkbox)
                }
            }
            .padding(8)
        }
        }
    }

    // MARK: - ICO

    private var iconSizes: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("ICO 尺寸")
                .settingsLabel()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    ForEach(IconEncoder.sizes, id: \.self) { size in
                        Toggle(isOn: includes(size)) {
                            Text(verbatim: "\(size)")
                                .monospacedDigit()
                                .fixedSize()
                        }
                        .toggleStyle(.checkbox)
                        // An ICO needs at least one size, so the last one stays on.
                        .disabled(appVM.settings.iconSizes == [size])
                    }
                }
                Text("比原圖大的尺寸會略過；不是正方形的圖會補上透明邊")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func includes(_ size: Int) -> Binding<Bool> {
        Binding {
            appVM.settings.iconSizes.contains(size)
        } set: { isOn in
            if isOn {
                appVM.settings.iconSizes.insert(size)
            } else {
                appVM.settings.iconSizes.remove(size)
            }
        }
    }

    // MARK: - SVG

    private var svgWidth: some View {
        @Bindable var vm = appVM

        return HStack {
            Text("SVG 寬度")
                .settingsLabel()
            TextField("", value: $vm.settings.svgWidth, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(width: 100)
                .onChange(of: appVM.settings.svgWidth) { _, newValue in
                    let allowed = min(max(newValue, 1), SVGRenderer.maxWidth)
                    if allowed != newValue {
                        appVM.settings.svgWidth = allowed
                    }
                }
            Text("px")
                .foregroundStyle(.secondary)
            Text("SVG 沒有固定像素，高度會照比例")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
