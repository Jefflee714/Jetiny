import SwiftUI

/// Batch file renaming, with live preview and undo.
///
/// Accepts every file type, not just media: renaming is useful for any file.
@MainActor
final class RenameModule: AppModule {
    let id = "rename"
    var title: LocalizedStringKey { "批次修改檔名" }
    let systemImage = "textformat.abc"

    private let viewModel = RenameViewModel()

    var isEmpty: Bool { viewModel.renameItems.isEmpty }

    // MARK: File input

    func openFilePicker() { viewModel.openFilePicker() }
    func openFolderPicker() { viewModel.openFolderPicker() }
    func handleDrop(providers: [NSItemProvider]) -> Bool {
        viewModel.handleDrop(providers: providers)
    }
    func reset() { viewModel.clearAll() }

    // MARK: View composition

    func makeSidebar() -> AnyView {
        AnyView(RenameSidebarView().environment(viewModel))
    }

    func makeDetail() -> AnyView {
        AnyView(RenameDetailView().environment(viewModel))
    }

    // makeOverlay() intentionally not implemented — renaming shows its results
    // inline in the detail view. The protocol's default returns nil.
}
