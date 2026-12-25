import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// State for the font feature: the list, what to make of it, and the running batch.
@Observable
@MainActor
final class TypefaceViewModel {

    var items: [TypefaceItem] = []
    var selectedItemIDs: Set<UUID> = []
    var settings = TypefaceSettings()

    let batchService = TypefaceBatchService()

    var isLoadingFiles = false
    var showBatchResults = false
    var showNotWritableError = false

    /// How many files were left out the last time some were added, by reason.
    private(set) var rejectedCollectionCount = 0
    private(set) var rejectedWOFF2Count = 0
    /// One notice for every reason: of two at the same time, only one would appear.
    var showRejectionNotice = false

    let readsWOFF2: Bool

    init(readsWOFF2: Bool = WOFF2Reading.isSafe) {
        self.readsWOFF2 = readsWOFF2
    }

    var canStart: Bool {
        !items.isEmpty && !settings.formats.isEmpty && !batchService.isProcessing && !isLoadingFiles
    }

    // MARK: - File input

    func openFilePicker() {
        // What is not taken can be picked too, to be told why rather than finding it
        // greyed out.
        let extensions = TypefaceItem.supportedExtensions.union(TypefaceItem.collectionExtensions)
        guard let urls = FileImporter.pickFiles(
            allowedContentTypes: extensions.sorted().compactMap { UTType(filenameExtension: $0) },
            message: L("選擇要轉檔的字體")
        ) else { return }
        addFiles(urls: urls)
    }

    func openFolderPicker() {
        guard let urls = FileImporter.pickFolders(message: L("選擇包含字體的資料夾")) else { return }
        addFiles(urls: urls)
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        Task {
            let urls = await FileImporter.urls(from: providers)
            guard !urls.isEmpty else { return }
            addFiles(urls: urls)
        }
        return true
    }

    @discardableResult
    func addFiles(urls: [URL]) -> Task<Void, Never> {
        isLoadingFiles = true
        return Task { [readsWOFF2] in
            let (found, collections, woff2) = await Task.detached(priority: .userInitiated) {
                var collections = 0, woff2 = 0
                let found = FileDiscovery.discover(at: urls) { url -> TypefaceItem? in
                    let type = url.pathExtension.lowercased()
                    if TypefaceItem.collectionExtensions.contains(type) { collections += 1 }
                    if type == "woff2", !readsWOFF2 {
                        woff2 += 1
                        return nil
                    }
                    return TypefaceItem(url: url)
                }
                let sorted = found.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
                return (sorted, collections, woff2)
            }.value

            let known = Set(items.map(\.url))
            items += found.filter { !known.contains($0.url) }
            isLoadingFiles = false
            rejectedCollectionCount = collections
            rejectedWOFF2Count = woff2
            showRejectionNotice = collections + woff2 > 0
        }
    }

    // MARK: - List management

    func clearAll() {
        if batchService.isProcessing { batchService.cancel() }
        items.removeAll()
        selectedItemIDs.removeAll()
        showBatchResults = false
    }

    func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        selectedItemIDs.subtract(ids)
    }

    func selectOutputDirectory() {
        guard let url = FileImporter.pickSingleFolder(message: L("選擇輸出資料夾")) else { return }
        settings.outputDirectoryURL = url
    }

    // MARK: - Batch

    func startBatch() async {
        guard canStart else { return }
        if let directory = settings.outputDirectoryURL,
           !FileManager.default.isWritableFile(atPath: directory.path) {
            showNotWritableError = true
            return
        }
        showBatchResults = false
        await batchService.startBatch(items: items, settings: settings)
        // Cleared while it was running: there is nothing left to report on.
        showBatchResults = !items.isEmpty
    }

    func cancelBatch() {
        batchService.cancel()
    }

    func dismissBatchResults() {
        showBatchResults = false
    }

    func showOutputInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(batchService.outputURLs)
    }
}
