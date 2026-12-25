import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The composed preview, on its way back from the thread that made it.
///
/// `CGImage` is not `Sendable`. This one is created inside the detached task and
/// never touched there again, which is the case `@unchecked` exists for. Declared
/// at file scope rather than nested in the view model: a type nested inside a
/// `@MainActor` class is easy to misread as being isolated to it, and this one
/// must not be.
private struct CanvasPreviewOutput: @unchecked Sendable {
    let image: CGImage
    let placement: CanvasLayout.Placement
}

/// One composed grid thumbnail on its way back from the render pool. Same
/// `@unchecked` reasoning as `CanvasPreviewOutput`: created in the child task,
/// never touched there again.
private struct CanvasGridThumb: @unchecked Sendable {
    let id: UUID
    let image: CGImage?
}

/// State for the unified-layout feature: the queued images, the batch rules, the
/// live preview, and the running batch.
@Observable
@MainActor
final class CanvasViewModel {

    var items: [CanvasItem] = []
    var selectedItemID: UUID?
    var settings = CanvasSettings()

    let batchService = CanvasBatchService()

    var isLoadingFiles = false
    var showBatchResults = false
    var showNotWritableError = false

    /// How many SVG files were left out the last time files were added.
    private(set) var rejectedSVGCount = 0
    var showSVGNotice = false

    // MARK: - Preview

    /// The composed canvas for the selected image, produced by the *same* pipeline
    /// that writes the files. Nil while it is being computed, or when it failed.
    private(set) var previewImage: CGImage?
    private(set) var previewPlacement: CanvasLayout.Placement?
    private(set) var previewFailure: CanvasFailure?
    private(set) var isPreviewing = false

    private var previewTask: Task<Void, Never>?

    // MARK: - Preview guides

    /// Draw the padding ring over the preview. Preview-only, and deliberately
    /// *not* in `CanvasSettings`: that struct is the output contract, and a guide
    /// that never reaches a written file has no business in it. Keeping it here
    /// also means changing the colour does not invalidate the rendered preview.
    var showPaddingGuide = true

    /// Colour of the padding hatching. Pink by default because nothing in a
    /// vendor logo is likely to be pink enough to hide it.
    var paddingGuideColor: Color = .pink

    /// Show the single large preview above the grid. Off gives the grid the
    /// whole column, which is what you want once you are checking evenness
    /// across the set rather than tuning one image.
    var showPreview = true

    // MARK: - Result grid

    /// Longest thumbnail edge, in canvas units. The grid composes at this size
    /// rather than at output size — see `CanvasSettings.thumbnailRules`.
    private static let gridThumbnailSide = 200

    /// How many thumbnails compose at once. Deliberately modest: this runs while
    /// the user is dragging a stepper, and it must not starve the interface or
    /// the real batch.
    private static let gridConcurrency = 4

    var gridBackground: CanvasGridBackground = .checkerboard

    private(set) var gridImages: [UUID: CGImage] = [:]

    /// Images that could not be composed. Held separately from `gridImages`
    /// rather than as a nil value in it — a dictionary drops the key on nil
    /// assignment, which would make "failed" and "not rendered yet" the same
    /// state, and the grid needs to tell those apart.
    private(set) var gridFailedIDs: Set<UUID> = []

    private(set) var isBuildingGrid = false

    private var gridTask: Task<Void, Never>?

    /// One in-flight recompose per item, for single-tile refreshes. Keyed so that
    /// dragging a slider replaces that item's pending work instead of queueing a
    /// new render per frame.
    private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]

    // MARK: - Derived

    var selectedItem: CanvasItem? {
        items.first { $0.id == selectedItemID }
    }

    /// Files with no alpha channel. They still place correctly — near-white
    /// trimming keeps the sizing consistent — but they land as white rectangles
    /// rather than cut-outs, which the user should hear before the batch, not after.
    var opaqueSourceCount: Int {
        items.filter { !$0.hasAlpha }.count
    }

    var canStart: Bool {
        !items.isEmpty && !batchService.isProcessing && !isLoadingFiles
    }

    // MARK: - File input

    func openFilePicker() {
        guard let urls = FileImporter.pickFiles(
            allowedContentTypes: [.image],
            message: L("選擇要統一版面的圖片")
        ) else { return }
        addFiles(urls: urls)
    }

    func openFolderPicker() {
        guard let urls = FileImporter.pickFolders(
            message: L("選擇包含圖片的資料夾")
        ) else { return }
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

    private func addFiles(urls: [URL]) {
        isLoadingFiles = true
        Task.detached(priority: .userInitiated) { [weak self] in
            // `CanvasItem.init?` is the acceptance test as well as the constructor:
            // it returns nil for anything that is not a still image.
            var svgCount = 0
            let found = FileDiscovery.discover(at: urls) { url -> CanvasItem? in
                if CanvasItem.isSVG(url) { svgCount += 1 }
                return CanvasItem(url: url)
            }
            let rejected = svgCount
            await MainActor.run {
                guard let self else { return }
                let known = Set(self.items.map(\.url))
                self.items.append(contentsOf: found.filter { !known.contains($0.url) })
                self.isLoadingFiles = false
                self.rejectedSVGCount = rejected
                self.showSVGNotice = rejected > 0
                if self.selectedItemID == nil { self.selectedItemID = self.items.first?.id }
                self.regeneratePreview()
            }
        }
    }

    // MARK: - List management

    func clearAll() {
        previewTask?.cancel()
        gridTask?.cancel()
        thumbnailTasks.values.forEach { $0.cancel() }
        thumbnailTasks.removeAll()
        if batchService.isProcessing { batchService.cancel() }
        items.removeAll()
        selectedItemID = nil
        clearPreview()
        gridImages = [:]
        gridFailedIDs = []
        showBatchResults = false
        // Artwork for files that are no longer queued is memory with no reader.
        Task { await CanvasArtworkCache.shared.removeAll() }
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        if selectedItemID == id { selectedItemID = items.first?.id }
        regeneratePreview()
    }

    func selectOutputDirectory() {
        guard let url = FileImporter.pickSingleFolder(
            message: L("選擇輸出資料夾")
        ) else { return }
        settings.outputDirectoryURL = url
    }

    // MARK: - Preview

    /// Recompute the preview for the selected image, debounced.
    ///
    /// Debounced because the settings panel is full of steppers: dragging one
    /// emits a value per frame, and each one would otherwise start a decode.
    func regeneratePreview() {
        previewTask?.cancel()

        guard let item = selectedItem else {
            clearPreview()
            return
        }

        let settings = settings
        let override = item.override
        let source = item.url

        isPreviewing = true
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }

            // The return type is spelled out: a multi-statement closure gets no
            // inference, and the error when it is missing points at the wrong line.
            let outcome = await Task.detached(
                priority: .userInitiated
            ) { () -> Result<CanvasPreviewOutput, CanvasFailure> in
                do {
                    let made = try await CanvasRenderer.makeImageUsingCache(
                        source: source, settings: settings, override: override
                    )
                    return .success(
                        CanvasPreviewOutput(image: made.image, placement: made.placement)
                    )
                } catch {
                    return .failure(CanvasFailure.wrapping(error))
                }
            }.value

            guard !Task.isCancelled else { return }

            switch outcome {
            case .success(let output):
                previewImage = output.image
                previewPlacement = output.placement
                previewFailure = nil
            case .failure(let failure):
                previewImage = nil
                previewPlacement = nil
                previewFailure = failure
            }
            isPreviewing = false
        }
    }

    private func clearPreview() {
        previewImage = nil
        previewPlacement = nil
        previewFailure = nil
        isPreviewing = false
    }

    // MARK: - Result grid

    /// Recompose every queued image at thumbnail size.
    ///
    /// Debounced harder than the single preview: one stepper drag would otherwise
    /// restart the whole set on every frame. Results land one at a time so the
    /// grid fills in progressively instead of staying blank until the last image
    /// is done — with two hundred logos that difference is the whole experience.
    ///
    /// Failures are recorded rather than dropped. A tile marked failed is
    /// information: that file will not survive the batch, and finding out now
    /// beats finding out from the results panel afterwards.
    func regenerateGrid() {
        gridTask?.cancel()

        guard !items.isEmpty else {
            gridImages = [:]
            gridFailedIDs = []
            isBuildingGrid = false
            return
        }

        let rules = settings.thumbnailRules(maxSide: Self.gridThumbnailSide)
        let jobs = items.map { (id: $0.id, url: $0.url, override: $0.override) }
        let limit = Self.gridConcurrency

        isBuildingGrid = true
        gridTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }

            var produced: [UUID: CGImage] = [:]
            var failed: Set<UUID> = []

            await withTaskGroup(of: CanvasGridThumb.self) { group in
                var next = 0

                func submit() {
                    guard next < jobs.count else { return }
                    let job = jobs[next]
                    next += 1
                    group.addTask {
                        let image = try? await CanvasRenderer.makeImageUsingCache(
                            source: job.url, settings: rules, override: job.override
                        ).image
                        return CanvasGridThumb(id: job.id, image: image)
                    }
                }

                for _ in 0..<min(limit, jobs.count) { submit() }

                // Publishing per completed thumbnail meant one dictionary copy
                // and one `@Observable` invalidation *each*, so fifty images cost
                // fifty full re-evaluations of a fifty-tile grid. Flushing on a
                // clock keeps the progressive fill while making the cost flat.
                var lastFlush = ContinuousClock.now

                for await thumb in group {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if let image = thumb.image {
                        produced[thumb.id] = image
                    } else {
                        failed.insert(thumb.id)
                    }

                    if ContinuousClock.now - lastFlush >= .milliseconds(100) {
                        gridImages = produced
                        gridFailedIDs = failed
                        lastFlush = .now
                    }
                    submit()
                }
            }

            guard !Task.isCancelled else { return }
            // The last flush is not optional: without it, whatever landed inside
            // the final 100 ms window would never be published.
            gridImages = produced
            gridFailedIDs = failed

            guard !Task.isCancelled else { return }
            isBuildingGrid = false
        }
    }

    /// Recompose one tile, leaving the rest of the grid alone.
    ///
    /// Editing a single image's override must not restart the whole set: with two
    /// hundred logos queued, dragging that one slider would otherwise rebuild
    /// every tile on every frame.
    func regenerateThumbnail(for id: UUID) {
        thumbnailTasks[id]?.cancel()

        guard let item = items.first(where: { $0.id == id }) else {
            thumbnailTasks[id] = nil
            return
        }

        let rules = settings.thumbnailRules(maxSide: Self.gridThumbnailSide)
        let source = item.url
        let override = item.override

        thumbnailTasks[id] = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }

            let thumb = await Task.detached(
                priority: .userInitiated
            ) { () -> CanvasGridThumb in
                let image = try? await CanvasRenderer.makeImageUsingCache(
                    source: source, settings: rules, override: override
                ).image
                return CanvasGridThumb(id: id, image: image)
            }.value

            guard !Task.isCancelled else { return }

            if let image = thumb.image {
                gridImages[id] = image
                gridFailedIDs.remove(id)
            } else {
                gridImages.removeValue(forKey: id)
                gridFailedIDs.insert(id)
            }
            thumbnailTasks[id] = nil
        }
    }

    // MARK: - Per-item override

    /// The selected image's departure from the batch rules, or `.none`.
    var selectedOverride: ItemOverride {
        selectedItem?.override ?? .none
    }

    /// Edit the selected image's override and refresh only what it affects.
    ///
    /// Funnelled through one method rather than exposing a binding into `items`,
    /// so that every edit is guaranteed to refresh the preview and that one tile.
    /// A binding would make forgetting either of those the default outcome.
    func updateSelectedOverride(_ edit: (inout ItemOverride) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == selectedItemID }) else { return }

        edit(&items[index].override)
        regeneratePreview()
        regenerateThumbnail(for: items[index].id)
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
        showBatchResults = true
    }

    func cancelBatch() {
        batchService.cancel()
    }

    func dismissBatchResults() {
        showBatchResults = false
    }

    func showOutputInFinder() {
        guard let url = batchService.firstOutputURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
