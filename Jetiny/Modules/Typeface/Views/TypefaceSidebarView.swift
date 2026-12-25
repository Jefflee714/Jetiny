import SwiftUI

struct TypefaceSidebarView: View {
    @Environment(TypefaceViewModel.self) private var fontVM
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var vm = fontVM

        VStack(spacing: 0) {
            if fontVM.items.isEmpty {
                TypefaceDropZoneView()
            } else {
                List(selection: $vm.selectedItemIDs) {
                    TypefaceDropHintRow(isTargeted: isDropTargeted)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))

                    ForEach(fontVM.items) { item in
                        TypefaceRowView(item: item) {
                            withAnimation { fontVM.remove([item.id]) }
                        }
                        .tag(item.id)
                        .contextMenu {
                            Button("移除") {
                                withAnimation { fontVM.remove([item.id]) }
                            }
                            Button("在 Finder 中顯示") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                // On the list, never on a row: a row that takes drops makes the whole
                // list refuse everything that is not over that row.
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    fontVM.handleDrop(providers: providers)
                }
                .onDeleteCommand {
                    withAnimation { fontVM.remove(fontVM.selectedItemIDs) }
                }
            }

            Divider()

            HStack {
                Button {
                    Task { await fontVM.startBatch() }
                } label: {
                    Label("開始轉檔", systemImage: "play.fill")
                }
                .disabled(!fontVM.canStart)
                .buttonStyle(.borderedProminent)

                Spacer()

                Button {
                    fontVM.clearAll()
                } label: {
                    Label("清除", systemImage: "trash")
                }
                .disabled(fontVM.items.isEmpty)
            }
            .padding(10)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("開啟檔案...") { fontVM.openFilePicker() }
                    Button("開啟資料夾...") { fontVM.openFolderPicker() }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        // Here and not in the detail view, which is rebuilt when the first font
        // arrives: that is just when this may have to appear.
        .alert("有些檔案沒有加入", isPresented: $vm.showRejectionNotice) {
            Button("知道了") { }
        } message: {
            rejections
        }
        .alert("無法寫入", isPresented: $vm.showNotWritableError) {
            Button("知道了") { }
        } message: {
            Text("輸出目錄沒有寫入權限，請選擇其他輸出路徑。")
        }
    }

    private var rejections: Text {
        var reasons: [Text] = []
        if fontVM.rejectedCollectionCount > 0 {
            reasons.append(Text("\(fontVM.rejectedCollectionCount) 個 TTC／OTC 檔沒有加入：這種檔一個裡面有多個字體，目前不支援。"))
        }
        if fontVM.rejectedWOFF2Count > 0 {
            reasons.append(Text("\(fontVM.rejectedWOFF2Count) 個 WOFF2 檔沒有加入：\n這個 macOS 版本讀它有安全漏洞。\n更新到 15.8.3、26.7.3、27.2.1\n或更新的版本就能加入。"))
        }
        // A single text, because a notice shows no more than that.
        return reasons.dropFirst().reduce(reasons.first ?? Text(verbatim: "")) { $0 + Text(verbatim: "\n\n") + $1 }
    }
}

// MARK: - Empty state

private struct TypefaceDropZoneView: View {
    @Environment(TypefaceViewModel.self) private var fontVM
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            TypefaceSymbol()
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text("拖放字體到這裡")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text(fontVM.readsWOFF2 ? "支援 TTF、OTF、WOFF、WOFF2" : "支援 TTF、OTF、WOFF")
                .font(.caption)
                .foregroundStyle(.tertiary)

            HStack(spacing: 8) {
                Button("選擇檔案") { fontVM.openFilePicker() }
                Button("選擇資料夾") { fontVM.openFolderPicker() }
            }
            .padding(.top, 8)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 4])
                )
                .padding(8)
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            fontVM.handleDrop(providers: providers)
        }
    }
}

/// Lights up while a drag is over the list, which is what takes the drop.
private struct TypefaceDropHintRow: View {
    @Environment(TypefaceViewModel.self) private var fontVM
    let isTargeted: Bool

    var body: some View {
        HStack {
            if fontVM.isLoadingFiles {
                ProgressView().controlSize(.small)
                Text("讀取中...")
            } else {
                Image(systemName: "plus.circle.dashed")
                Text("拖放更多字體")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(isTargeted ? Color.accentColor.opacity(0.1) : Color.clear)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.2),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        }
    }
}

// MARK: - File row

private struct TypefaceRowView: View {
    let item: TypefaceItem
    let onRemove: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            TypefaceSymbol()
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.fileSize.formattedFileSize)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(item.url.pathExtension.uppercased())
                .font(.system(size: 9, weight: .medium))
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 3))

            Button(action: onRemove) {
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
    }
}

/// "Aa". In Chinese the system would draw this symbol as the word for "format",
/// which says nothing about fonts.
struct TypefaceSymbol: View {
    var body: some View {
        Image(systemName: "textformat")
            .environment(\.locale, Locale(identifier: "en"))
    }
}
