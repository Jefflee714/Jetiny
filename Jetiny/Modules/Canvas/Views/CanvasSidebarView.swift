import SwiftUI

struct CanvasSidebarView: View {
    @Environment(CanvasViewModel.self) private var appVM
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var vm = appVM

        VStack(spacing: 0) {
            if appVM.items.isEmpty {
                CanvasDropZoneView()
            } else {
                List(selection: $vm.selectedItemID) {
                    CanvasDropTargetRow(isTargeted: isDropTargeted)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))

                    ForEach(appVM.items) { item in
                        CanvasRowView(item: item) {
                            withAnimation { appVM.remove(id: item.id) }
                        }
                        .tag(item.id)
                        .contextMenu {
                            Button("移除") {
                                withAnimation { appVM.remove(id: item.id) }
                            }
                            Button("在 Finder 中顯示") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                // The drop target is the whole list, never a row. An `.onDrop` on any
                // row makes the List's outline view register for file URLs itself and
                // reject every drop that is not over that one row — so the strip above
                // used to be the only place that accepted more files, and it scrolls
                // out of view.
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    appVM.handleDrop(providers: providers)
                }
                // Selection drives the preview, and the preview is the whole point
                // of the selection — so it is recomputed here rather than being
                // left for each place that can change the selection to remember.
                .onChange(of: appVM.selectedItemID) { _, _ in
                    appVM.regeneratePreview()
                }
                .onDeleteCommand {
                    guard let id = appVM.selectedItemID else { return }
                    withAnimation { appVM.remove(id: id) }
                }
            }

            Divider()

            HStack {
                Button {
                    Task { await appVM.startBatch() }
                } label: {
                    Label("開始排版", systemImage: "play.fill")
                }
                .disabled(!appVM.canStart)
                .buttonStyle(.borderedProminent)

                Spacer()

                Button {
                    appVM.clearAll()
                } label: {
                    Label("清除", systemImage: "trash")
                }
                .disabled(appVM.items.isEmpty)
            }
            .padding(10)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("開啟檔案...") { appVM.openFilePicker() }
                    Button("開啟資料夾...") { appVM.openFolderPicker() }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        // Here and not in the detail view, which is rebuilt when the first image
        // arrives: that is just when this may have to appear.
        .alert("有些檔案沒有加入", isPresented: $vm.showSVGNotice) {
            Button("知道了") { }
        } message: {
            Text("\(appVM.rejectedSVGCount) 個 SVG 檔沒有加入：統一版面不支援 SVG。請先在「圖片壓縮」轉成 PNG，再加進來。")
        }
    }
}

// MARK: - Empty state

struct CanvasDropZoneView: View {
    @Environment(CanvasViewModel.self) private var appVM
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text("拖放圖片到這裡")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("每張圖都會置中放進同樣大小的版面")
                .font(.caption)
                .foregroundStyle(.tertiary)

            HStack(spacing: 8) {
                Button("選擇檔案") { appVM.openFilePicker() }
                Button("選擇資料夾") { appVM.openFolderPicker() }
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
            appVM.handleDrop(providers: providers)
        }
    }
}

/// The strip at the top of a non-empty list, inviting more files. Display only:
/// it lights up while a drag is over the list, which is what receives the drop.
struct CanvasDropTargetRow: View {
    @Environment(CanvasViewModel.self) private var appVM
    let isTargeted: Bool

    var body: some View {
        HStack {
            if appVM.isLoadingFiles {
                ProgressView().controlSize(.small)
                Text("讀取中...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "plus.circle.dashed")
                    .foregroundStyle(.secondary)
                Text("拖放更多圖片")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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
