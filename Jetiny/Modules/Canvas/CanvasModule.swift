import SwiftUI

/// Unified layout: a fixed canvas, and every image placed on it by the same rules.
///
/// The workflow it replaces is opening a photo editor, building a 500×500
/// document, and dragging each vendor logo in by hand.
///
/// Owns its `CanvasViewModel` and injects it into every view it hands back, so the
/// shell never references a type from this module.
@MainActor
final class CanvasModule: AppModule {
    let id = "canvas"
    var title: LocalizedStringKey { "統一版面" }
    let systemImage = "square.on.square.dashed"

    private let viewModel = CanvasViewModel()

    var isEmpty: Bool { viewModel.items.isEmpty }

    // MARK: File input

    func openFilePicker() { viewModel.openFilePicker() }
    func openFolderPicker() { viewModel.openFolderPicker() }
    func handleDrop(providers: [NSItemProvider]) -> Bool {
        viewModel.handleDrop(providers: providers)
    }
    func reset() { viewModel.clearAll() }

    // MARK: Lifecycle

    /// Clear this module's own scratch directory. Files are encoded there and then
    /// moved into place, so a crash mid-batch leaves partial files here — never in
    /// the user's folder, but they still need clearing.
    func prepareForLaunch() {
        CanvasRenderer.clearTempDirectory()
    }

    // MARK: View composition

    func makeSidebar() -> AnyView {
        AnyView(CanvasSidebarView().environment(viewModel))
    }

    func makeDetail() -> AnyView {
        AnyView(
            CanvasDetailView()
                .modifier(CanvasAlerts())
                .environment(viewModel)
        )
    }

    func makeOverlay() -> AnyView? {
        guard viewModel.batchService.isProcessing || viewModel.showBatchResults else {
            return nil
        }
        return AnyView(CanvasOverlayView().environment(viewModel))
    }
}

// MARK: - Alerts

private struct CanvasAlerts: ViewModifier {
    @Environment(CanvasViewModel.self) private var appVM

    func body(content: Content) -> some View {
        @Bindable var vm = appVM

        content
            .alert("無法寫入", isPresented: $vm.showNotWritableError) {
                Button("知道了") { }
            } message: {
                Text("輸出目錄沒有寫入權限，請選擇其他輸出路徑。")
            }
    }
}
