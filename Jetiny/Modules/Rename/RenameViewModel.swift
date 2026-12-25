import Foundation
import SwiftUI
import UniformTypeIdentifiers

@Observable
@MainActor
class RenameViewModel {
    var renameItems: [RenameItem] = []
    var selectedItemIDs: Set<UUID> = []
    var settings = RenameSettings()
    var previews: [RenamePreview] = []
    var isProcessing = false
    var results: [RenameResult] = []
    var showResults = false
    var isLoadingFiles = false
    var showConfirmAlert = false

    // Undo
    private(set) var undoRecord: RenameUndoRecord?
    var isUndoing = false

    private var previewTask: Task<Void, Never>?

    // MARK: - Computed Properties

    var validCount: Int {
        previews.filter {
            !$0.isSkipped && !$0.isEmpty && !$0.hasConflict && !$0.existsOnDisk
            && !$0.isUnchanged && !$0.hasIllegalChars && !$0.isTooLong && !$0.startsWithDot
        }.count
    }

    var hasConflicts: Bool {
        previews.contains { $0.hasConflict }
    }

    var conflictCount: Int {
        previews.filter { $0.hasConflict }.count
    }

    var existsOnDiskCount: Int {
        previews.filter { $0.existsOnDisk }.count
    }

    var skippedCount: Int {
        previews.filter { $0.isSkipped }.count
    }

    var unchangedCount: Int {
        previews.filter { $0.isUnchanged }.count
    }

    var emptyCount: Int {
        previews.filter { $0.isEmpty }.count
    }

    var illegalCharsCount: Int {
        previews.filter { $0.hasIllegalChars }.count
    }

    var tooLongCount: Int {
        previews.filter { $0.isTooLong }.count
    }

    var startsWithDotCount: Int {
        previews.filter { $0.startsWithDot }.count
    }

    /// Files are being moved right now. Renaming, undoing and clearing each wait for
    /// this to be over: a second one would work from names that are about to change,
    /// and the record needed to undo the first would be lost.
    var isBusy: Bool {
        isProcessing || isUndoing
    }

    var canUndo: Bool {
        undoRecord != nil && !isBusy
    }

    var successCount: Int {
        results.filter { if case .success = $0.status { return true } else { return false } }.count
    }

    var failedResults: [RenameResult] {
        results.filter { if case .failed = $0.status { return true } else { return false } }
    }

    // MARK: - File Import (ALL file types)

    func openFilePicker() {
        // allowedContentTypes: nil — renaming accepts ALL file types, deliberately.
        guard let urls = FileImporter.pickFiles(
            allowedContentTypes: nil,
            message: L("選擇要重新命名的檔案")
        ) else { return }
        addFilesAsync(urls: urls)
    }

    func openFolderPicker() {
        guard let urls = FileImporter.pickFolders(
            message: L("選擇包含要重新命名檔案的資料夾")
        ) else { return }
        addFilesAsync(urls: urls)
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }

        Task {
            let urls = await FileImporter.urls(from: providers)
            guard !urls.isEmpty else { return }
            addFilesAsync(urls: urls)
        }
        return true
    }

    private func addFilesAsync(urls: [URL]) {
        isLoadingFiles = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let newItems = RenameService.discoverFiles(at: urls)
            await MainActor.run {
                guard let self else { return }
                // Deduplicate by URL
                let existingURLs = Set(self.renameItems.map(\.url))
                let unique = newItems.filter { !existingURLs.contains($0.url) }
                self.renameItems.append(contentsOf: unique)
                self.isLoadingFiles = false
                self.regeneratePreviews()
            }
        }
    }

    // MARK: - Item Management

    func clearAll() {
        guard !isBusy else { return }
        previewTask?.cancel()
        renameItems.removeAll()
        selectedItemIDs.removeAll()
        previews.removeAll()
    }

    func removeSelected() {
        renameItems.removeAll { selectedItemIDs.contains($0.id) }
        selectedItemIDs.removeAll()
        regeneratePreviews()
    }

    // MARK: - Preview Generation (debounced)

    func regeneratePreviews() {
        previewTask?.cancel()
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }

            let items = renameItems
            let settings = settings

            let newPreviews = await Task.detached(priority: .medium) {
                RenameService.generatePreviews(items: items, settings: settings)
            }.value

            if !Task.isCancelled {
                previews = newPreviews
            }
        }
    }

    // MARK: - Execution

    /// Show confirmation alert before renaming
    func confirmStartRenaming() {
        showConfirmAlert = true
    }

    func startRenaming() async {
        guard !isBusy, validCount > 0, !hasConflicts, existsOnDiskCount == 0 else { return }
        isProcessing = true

        let currentPreviews = previews
        let renameResults = await Task.detached(priority: .userInitiated) {
            RenameService.executeRenames(previews: currentPreviews)
        }.value

        results = renameResults
        isProcessing = false
        showResults = true

        // Every file that is no longer under its original name can be undone. That
        // includes one left under a temporary name, which is not a success.
        let undoEntries: [(newURL: URL, originalURL: URL)] = renameResults.compactMap { result in
            result.newURL.map { (newURL: $0, originalURL: result.originalURL) }
        }
        if !undoEntries.isEmpty {
            undoRecord = RenameUndoRecord(entries: undoEntries, timestamp: Date())
        }

        // Update items to reflect new URLs
        var updatedItems: [RenameItem] = []
        for result in renameResults {
            if let newURL = result.newURL {
                updatedItems.append(RenameItem(url: newURL))
            } else {
                // Keep original item for failed/skipped items
                if let originalItem = renameItems.first(where: { $0.url == result.originalURL }) {
                    updatedItems.append(originalItem)
                }
            }
        }
        renameItems = updatedItems
        selectedItemIDs.removeAll()
        regeneratePreviews()
    }

    func dismissResults() {
        showResults = false
        results.removeAll()
    }

    // MARK: - Undo

    func undoLastRename() async {
        guard !isBusy, let record = undoRecord else { return }
        isUndoing = true

        let result = await Task.detached(priority: .userInitiated) {
            RenameService.undoRenames(record: record)
        }.value

        isUndoing = false
        undoRecord = nil

        // Show each file under the name it has now, where it was in the list: the
        // order decides the numbering. The disk cannot be asked instead, because an
        // original name being in use does not mean it is this file using it.
        var restored: [URL: RenameItem] = [:]
        for (entry, outcome) in zip(record.entries, result) {
            restored[entry.newURL] = RenameItem(url: outcome.currentURL)
        }
        renameItems = renameItems.map { restored.removeValue(forKey: $0.url) ?? $0 }
        // Files taken off the list since then come back at the end.
        renameItems += record.entries.compactMap { restored[$0.newURL] }

        selectedItemIDs.removeAll()
        regeneratePreviews()
    }
}
