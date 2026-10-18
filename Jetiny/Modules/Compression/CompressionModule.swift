import SwiftUI

/// Image compression, format conversion, watermarking, and video-to-GIF.
///
/// Owns its `CompressionViewModel` and injects it into every view it hands back, so the
/// shell never references a compression-specific type.
@MainActor
final class CompressionModule: AppModule {
    let id = "compression"
    var title: LocalizedStringKey { "圖片壓縮" }
    let systemImage = "photo.on.rectangle.angled"

    private let viewModel = CompressionViewModel()

    var isEmpty: Bool { viewModel.mediaItems.isEmpty }

    // MARK: File input

    func openFilePicker() { viewModel.openFilePicker() }
    func openFolderPicker() { viewModel.openFolderPicker() }
    func handleDrop(providers: [NSItemProvider]) -> Bool {
        viewModel.handleDrop(providers: providers)
    }
    func reset() { viewModel.clearAll() }

    // MARK: Lifecycle

    /// Remove temp files left by a previous session. Writes go to a temp file and
    /// are then moved into place, so a crash mid-batch leaves partial files here —
    /// never in the user's directory, but they still need clearing.
    func prepareForLaunch() {
        FileService.cleanupTempFiles()
    }

    // MARK: View composition

    func makeSidebar() -> AnyView {
        AnyView(CompressionSidebarView().environment(viewModel))
    }

    func makeDetail() -> AnyView {
        // The alerts live here rather than in the shell: they are all about
        // compression state (large images, long videos, disk space, permissions),
        // and the shell must not know about any of that.
        AnyView(
            DetailView()
                .modifier(CompressionAlerts())
                .environment(viewModel)
        )
    }

    func makeOverlay() -> AnyView? {
        guard viewModel.batchService.isProcessing || viewModel.showBatchResults else {
            return nil
        }
        return AnyView(ProcessingOverlayView().environment(viewModel))
    }
}

// MARK: - Alerts

/// Compression-specific alerts, moved out of the shell along with the module.
private struct CompressionAlerts: ViewModifier {
    @Environment(CompressionViewModel.self) private var appVM

    func body(content: Content) -> some View {
        @Bindable var vm = appVM

        content
            .alert("大圖片提示", isPresented: $vm.showLargeImageAlert) {
                Button("知道了") {
                    appVM.showLargeImageAlert = false
                }
            } message: {
                let count = appVM.largeImageItems.count
                let maxMP = appVM.largeImageItems.map(\.megapixels).max() ?? 0
                Text("有 \(count) 張圖片超過 3000 萬像素（最大 \(String(format: "%.0f", maxMP))MP），建議先調整解析度以節省記憶體和加速處理。")
            }
            .alert("長影片提示", isPresented: $vm.showLongVideoWarning) {
                Button("繼續轉換") {
                    Task { await appVM.confirmLongVideoProcessing() }
                }
                Button("取消", role: .cancel) { }
            } message: {
                let count = appVM.longVideoItems.count
                Text("有 \(count) 個影片超過 30 秒，轉換為 GIF 可能產生非常大的檔案。")
            }
            .alert("磁碟空間不足", isPresented: $vm.insufficientDiskSpace) {
                Button("知道了") { }
            } message: {
                Text("輸出目錄的可用空間可能不足，請清理磁碟或選擇其他輸出路徑。")
            }
            .alert("無法寫入", isPresented: $vm.showNotWritableError) {
                Button("知道了") { }
            } message: {
                Text("輸出目錄沒有寫入權限，請選擇其他輸出路徑。")
            }
    }
}
