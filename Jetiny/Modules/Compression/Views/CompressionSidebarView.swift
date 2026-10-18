import SwiftUI

struct CompressionSidebarView: View {
    @Environment(CompressionViewModel.self) private var appVM

    var body: some View {
        VStack(spacing: 0) {
            if appVM.mediaItems.isEmpty {
                DropZoneView()
            } else {
                FileListView()
            }

            Divider()

            // Bottom toolbar
            HStack {
                Button {
                    Task { await appVM.startProcessing() }
                } label: {
                    Label("開始轉換", systemImage: "play.fill")
                }
                .disabled(appVM.mediaItems.isEmpty || appVM.batchService.isProcessing)
                .buttonStyle(.borderedProminent)

                Spacer()

                Button {
                    appVM.clearAll()
                } label: {
                    Label("清除", systemImage: "trash")
                }
                .disabled(appVM.mediaItems.isEmpty)
            }
            .padding(10)
        }
    }
}
