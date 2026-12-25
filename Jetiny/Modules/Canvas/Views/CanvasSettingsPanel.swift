import SwiftUI

/// The batch rules, as a form.
///
/// Laid out with `Grid` rather than a fixed-width label column: the labels align
/// themselves to the widest one, so a translation that runs longer than the
/// Chinese source widens the column instead of truncating inside it.
struct CanvasSettingsPanel: View {
    var body: some View {
        CanvasSizeSection()
        CanvasPlacementSection()
        CanvasSourceSection()
        CanvasOutputSection()
        // Last, and only when something is selected: it is the exception to
        // everything above it, so it reads better after the rules it departs from.
        CanvasItemOverridePanel()
    }
}

// MARK: - Canvas size

private struct CanvasSizeSection: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM

        GroupBox("版面") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("尺寸")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            CanvasPixelField(value: canvasWidth, range: CanvasSettings.canvasRange)
                            Text("×").foregroundStyle(.secondary)
                            CanvasPixelField(value: canvasHeight, range: CanvasSettings.canvasRange)
                            Text("px").foregroundStyle(.secondary)
                        }

                        // Its own line rather than trailing the fields: on the
                        // same row it was the first thing the layout squeezed,
                        // and it truncated to an unreadable stub.
                        Toggle(isOn: aspectLocked) {
                            Label(
                                "鎖定比例",
                                systemImage: appVM.settings.isAspectLocked ? "lock.fill" : "lock.open"
                            )
                        }
                        .toggleStyle(.button)
                        .font(.caption)
                    }
                }

                GridRow {
                    Text("輸出倍率")
                    HStack(spacing: 8) {
                        Picker("", selection: $vm.settings.scaleMultiplier) {
                            Text("1×").tag(1)
                            Text("2×").tag(2)
                            Text("3×").tag(3)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()

                        let size = vm.settings.outputSize
                        Text("實際輸出 \(Int(size.width)) × \(Int(size.height)) px")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
        }
    }

    // MARK: Canvas bindings

    // Width and height go through the settings' own setters so the ratio lock can
    // carry one dimension with the other. A plain `$vm.settings.canvasWidth`
    // would bypass it.

    private var canvasWidth: Binding<Int> {
        Binding(
            get: { appVM.settings.canvasWidth },
            set: { appVM.settings.setCanvasWidth($0) }
        )
    }

    private var canvasHeight: Binding<Int> {
        Binding(
            get: { appVM.settings.canvasHeight },
            set: { appVM.settings.setCanvasHeight($0) }
        )
    }

    private var aspectLocked: Binding<Bool> {
        Binding(
            get: { appVM.settings.isAspectLocked },
            set: { appVM.settings.setAspectLocked($0) }
        )
    }
}

// MARK: - Placement

private struct CanvasPlacementSection: View {
    @Environment(CanvasViewModel.self) private var appVM
    @State private var separateEdges = false

    var body: some View {
        @Bindable var vm = appVM

        GroupBox("擺放") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("內距")
                    VStack(alignment: .leading, spacing: 8) {
                        if separateEdges {
                            // Two by two: four in a row are wider than the column.
                            HStack(spacing: 6) {
                                edgeField("上", value: $vm.settings.padding.top)
                                edgeField("下", value: $vm.settings.padding.bottom)
                            }
                            HStack(spacing: 6) {
                                edgeField("左", value: $vm.settings.padding.left)
                                edgeField("右", value: $vm.settings.padding.right)
                            }
                        } else {
                            HStack(spacing: 6) {
                                CanvasPixelField(
                                    value: Binding(
                                        get: { vm.settings.padding.top },
                                        set: { vm.settings.padding = EdgeInsetsPx(uniform: $0) }
                                    ),
                                    range: 0...5_000
                                )
                                Text("px").foregroundStyle(.secondary)
                            }
                        }

                        Toggle("四邊分開設定", isOn: $separateEdges)
                            .toggleStyle(.checkbox)
                            .font(.caption)

                        Text("內距決定安全框，圖片會等比縮到剛好塞得進去。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                GridRow {
                    Text("對齊")
                    AlignmentGrid(selection: $vm.settings.alignment)
                }

                GridRow {
                    Text("放大")
                    Toggle("圖片放大至畫布大小", isOn: $vm.settings.allowUpscale)
                        .toggleStyle(.checkbox)
                }

                GridRow {
                    Text("內距輔助線")
                    HStack(spacing: 8) {
                        Toggle("在預覽上標出內距", isOn: $vm.showPaddingGuide)
                            .toggleStyle(.checkbox)
                        ColorPicker("", selection: $vm.paddingGuideColor, supportsOpacity: false)
                            .labelsHidden()
                            .disabled(!appVM.showPaddingGuide)
                    }
                }

                GridRow {
                    Text("檢視")
                    Toggle("顯示單張預覽", isOn: $vm.showPreview)
                        .toggleStyle(.checkbox)
                }
            }
            .padding(8)
        }
        .onChange(of: separateEdges) { _, isSeparate in
            // Collapsing back to one number has to pick one; the top edge is the
            // one the user just saw first. Without this the panel would show a
            // single value while three different ones stayed in effect.
            if !isSeparate {
                vm.settings.padding = EdgeInsetsPx(uniform: vm.settings.padding.top)
            }
        }
    }

    private func edgeField(_ label: LocalizedStringKey, value: Binding<Int>) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            CanvasPixelField(value: value, range: 0...5_000, width: 56)
        }
    }
}

/// The nine placement positions, as the nine-square grid they are.
private struct AlignmentGrid: View {
    @Binding var selection: CanvasAlignment

    private let rows: [[CanvasAlignment]] = [
        [.topLeft, .top, .topRight],
        [.left, .center, .right],
        [.bottomLeft, .bottom, .bottomRight]
    ]

    var body: some View {
        VStack(spacing: 3) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(rows[row], id: \.self) { alignment in
                        Button {
                            selection = alignment
                        } label: {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(selection == alignment
                                      ? Color.accentColor
                                      : Color.secondary.opacity(0.15))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help(Text(alignment.displayName))
                    }
                }
            }
        }
    }
}

private extension CanvasAlignment {
    var displayName: LocalizedStringKey {
        switch self {
        case .topLeft:     "左上"
        case .top:         "上"
        case .topRight:    "右上"
        case .left:        "左"
        case .center:      "置中"
        case .right:       "右"
        case .bottomLeft:  "左下"
        case .bottom:      "下"
        case .bottomRight: "右下"
        }
    }
}

// MARK: - Source handling

private struct CanvasSourceSection: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM

        GroupBox("來源處理") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("自帶留白")
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("先裁掉圖片本身的留白", isOn: $vm.settings.trimWhitespace)
                            .toggleStyle(.checkbox)
                        Text("關掉的話，出廠就帶留白的圖會看起來比別張小。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if vm.settings.trimWhitespace {
                    GridRow {
                        Text("判斷方式")
                        Picker("", selection: $vm.settings.trimMode) {
                            Text("自動").tag(ContentBounds.TrimMode.auto)
                            Text("透明區").tag(ContentBounds.TrimMode.alpha)
                            Text("接近白色").tag(ContentBounds.TrimMode.nearWhite)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }

                    GridRow {
                        Text("容差")
                        HStack(spacing: 8) {
                            Slider(value: $vm.settings.trimTolerance, in: 0...0.2)
                                .frame(width: 160)
                            Text(String(format: "%.2f", vm.settings.trimTolerance))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(8)
        }
    }
}

// MARK: - Output

private struct CanvasOutputSection: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM

        GroupBox("輸出") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("背景")
                    HStack(spacing: 8) {
                        Picker("", selection: backgroundChoice) {
                            Text("透明").tag(BackgroundChoice.transparent)
                            Text("白色").tag(BackgroundChoice.white)
                            Text("自訂").tag(BackgroundChoice.custom)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()

                        if backgroundChoice.wrappedValue == .custom {
                            ColorPicker("", selection: customColor, supportsOpacity: false)
                                .labelsHidden()
                        }
                    }
                }

                GridRow {
                    Text("輸出位置")
                    HStack(spacing: 8) {
                        if let dir = vm.settings.outputDirectoryURL {
                            Text(dir.lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                            Button("清除") { vm.settings.outputDirectoryURL = nil }
                                .font(.caption)
                        } else {
                            Text("與原始檔案相同")
                                .foregroundStyle(.tertiary)
                        }
                        Button("選擇...") { appVM.selectOutputDirectory() }
                    }
                }

                GridRow {
                    Text("格式")
                    Text("PNG（永遠加上 _jetiny 後綴，不會覆蓋原檔）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }
    }

    // MARK: Background bridging

    private enum BackgroundChoice: Hashable { case transparent, white, custom }

    private var backgroundChoice: Binding<BackgroundChoice> {
        Binding(
            get: {
                let background = appVM.settings.background
                if background == .transparent { return .transparent }
                if background == .white { return .white }
                return .custom
            },
            set: { choice in
                switch choice {
                case .transparent: appVM.settings.background = .transparent
                case .white:       appVM.settings.background = .white
                case .custom:
                    // Start from something visibly not white, so that picking
                    // "custom" is not a no-op the user has to guess at.
                    let current = appVM.settings.background
                    if current == .transparent || current == .white {
                        appVM.settings.background = .solid(red: 0.1, green: 0.1, blue: 0.1)
                    }
                }
            }
        )
    }

    private var customColor: Binding<Color> {
        Binding(
            get: {
                if case .solid(let red, let green, let blue) = appVM.settings.background {
                    return Color(red: red, green: green, blue: blue)
                }
                return .white
            },
            set: { color in
                // Through sRGB explicitly: the picker can hand back a colour in a
                // wide-gamut space, and the drawing context is sRGB.
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                appVM.settings.background = .solid(
                    red: Double(rgb.redComponent),
                    green: Double(rgb.greenComponent),
                    blue: Double(rgb.blueComponent)
                )
            }
        )
    }
}
