import SwiftUI

/// One image's departure from the batch rules.
///
/// The workflow this completes: scan the grid, spot the one logo that reads a
/// touch small next to its neighbours, fix that one without disturbing the
/// twenty-nine that were already right.
///
/// Every control is tri-state in effect — a value, or "follow the batch". That
/// is what `ItemOverride`'s optionals buy: an untouched image keeps picking up
/// later changes to the global rules, and clearing an override puts it back in
/// the flock rather than freezing it at whatever the rules happened to say.
struct CanvasItemOverridePanel: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        if let item = appVM.selectedItem {
            GroupBox {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        Text("縮放")
                        scaleRow
                    }

                    GridRow {
                        Text("位移")
                        offsetRow
                    }

                    GridRow {
                        Text("自帶留白")
                        trimRow
                    }
                }
                .padding(8)
            } label: {
                header(for: item)
            }
        }
    }

    // MARK: Header

    private func header(for item: CanvasItem) -> some View {
        HStack(spacing: 6) {
            Text("單張調整")
            Text(item.fileName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if appVM.selectedOverride.isModified {
                Button("回復跟隨全域") {
                    appVM.updateSelectedOverride { $0.clear() }
                }
                .font(.caption)
            }
        }
    }

    // MARK: Rows

    private var scaleRow: some View {
        let override = appVM.selectedOverride
        return HStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { override.scale ?? 1 },
                    set: { new in appVM.updateSelectedOverride { $0.scale = new } }
                ),
                in: 0.25...3
            )
            .frame(width: 150)

            Text(verbatim: String(format: "%.2f×", override.scale ?? 1))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(override.scale == nil ? .tertiary : .secondary)

            followingBadge(isFollowing: override.scale == nil)
        }
    }

    private var offsetRow: some View {
        let override = appVM.selectedOverride
        // Half the canvas each way: enough to push artwork right off the edge if
        // that is what the user wants, without offering a number so large the
        // slider becomes unusable for the nudges this is actually for.
        let reach = max(16, appVM.settings.canvasWidth / 2)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("水平").font(.caption2).foregroundStyle(.secondary)
                CanvasPixelField(
                    value: Binding(
                        get: { Int(override.offsetX ?? 0) },
                        set: { new in appVM.updateSelectedOverride { $0.offsetX = Double(new) } }
                    ),
                    range: -reach...reach,
                    width: 60
                )

                Text("垂直").font(.caption2).foregroundStyle(.secondary)
                CanvasPixelField(
                    value: Binding(
                        get: { Int(override.offsetY ?? 0) },
                        set: { new in appVM.updateSelectedOverride { $0.offsetY = Double(new) } }
                    ),
                    range: -reach...reach,
                    width: 60
                )

                followingBadge(isFollowing: override.offsetX == nil && override.offsetY == nil)
            }

            Text("正值往右、往下。單位是畫布像素。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var trimRow: some View {
        let override = appVM.selectedOverride
        return Picker(
            "",
            selection: Binding<TrimChoice>(
                get: {
                    switch override.trimWhitespace {
                    case .none:  .follow
                    case .some(true):  .trim
                    case .some(false): .keep
                    }
                },
                set: { choice in
                    appVM.updateSelectedOverride { $0.trimWhitespace = choice.value }
                }
            )
        ) {
            Text("跟隨全域").tag(TrimChoice.follow)
            Text("裁掉").tag(TrimChoice.trim)
            Text("保留").tag(TrimChoice.keep)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder
    private func followingBadge(isFollowing: Bool) -> some View {
        if isFollowing {
            Text("跟隨")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        } else {
            Image(systemName: "pencil.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                .help(Text("這一項已覆寫，不再跟隨全域設定"))
        }
    }

    /// Segmented controls cannot bind to `Bool?` directly, and spelling the three
    /// states out beats a pair of toggles that can express a fourth, invalid one.
    private enum TrimChoice: Hashable {
        case follow, trim, keep

        var value: Bool? {
            switch self {
            case .follow: nil
            case .trim:   true
            case .keep:   false
            }
        }
    }
}
