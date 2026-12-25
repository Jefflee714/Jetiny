import SwiftUI

/// Font conversion between TTF, OTF, WOFF and WOFF2.
@MainActor
final class TypefaceModule: AppModule {
    let id = "typeface"
    var title: LocalizedStringKey { "字體轉檔" }
    let systemImage = "textformat"

    private let viewModel = TypefaceViewModel()

    var isEmpty: Bool { viewModel.items.isEmpty }

    // MARK: File input

    func openFilePicker() { viewModel.openFilePicker() }
    func openFolderPicker() { viewModel.openFolderPicker() }
    func handleDrop(providers: [NSItemProvider]) -> Bool {
        viewModel.handleDrop(providers: providers)
    }
    func reset() { viewModel.clearAll() }

    // MARK: Lifecycle

    /// Whatever an interrupted conversion left in this module's scratch folder.
    func prepareForLaunch() {
        TypefaceConverter.clearTempDirectory()
    }

    // MARK: View composition

    func makeSidebar() -> AnyView {
        AnyView(TypefaceSidebarView().environment(viewModel))
    }

    func makeDetail() -> AnyView {
        AnyView(TypefaceDetailView().environment(viewModel))
    }

    func makeOverlay() -> AnyView? {
        guard viewModel.batchService.isProcessing || viewModel.showBatchResults else { return nil }
        return AnyView(TypefaceOverlayView().environment(viewModel))
    }
}
