import Foundation

/// Drives a compression batch: builds the work units, hands them to the generic
/// `BatchRunner`, and owns the per-file task state the UI observes.
///
/// The split is deliberate. Scheduling, memory throttling, sleep prevention,
/// progress aggregation and cancellation are domain-agnostic and live in
/// `Core/Pipeline/BatchRunner`. Everything here is compression-specific: which
/// processor handles a file, what a result contains, what a failure means.
///
/// Adding a format means adding a `MediaProcessor` to `processors` below.
/// `BatchRunner` does not change.
@Observable
@MainActor
final class CompressionBatchService {

    /// Per-file state, in the order the user added the files.
    var tasks: [ProcessingTask] = []

    private let runner = BatchRunner()

    /// What is being converted right now, to be able to stop it. The runner by itself
    /// only keeps the rest from starting. Whatever does not look for a cancellation,
    /// such as a still image, simply finishes; what does stop leaves nothing in the
    /// user's folder, where files only ever arrive complete.
    @ObservationIgnored
    private var running: [UUID: Task<ProcessingResult, Error>] = [:]

    /// Order matters only in that the first processor claiming a file wins.
    private let processors: [any MediaProcessor] = [
        ImageProcessor(),
        VideoProcessor(),
        AnimationProcessor()
    ]

    // MARK: - Observable surface (unchanged for the UI)

    var isProcessing: Bool { runner.isRunning }
    /// Asked to stop, but not there yet. The system writes out a finished GIF in one
    /// go that cannot be interrupted, which takes seconds for a large one.
    var isCancelling: Bool { runner.isRunning && runner.isCancellationRequested }
    var overallProgress: Double { runner.overallProgress }
    var completedCount: Int { runner.succeededCount }
    var failedCount: Int { runner.failedCount }
    var totalCount: Int { runner.totalCount }

    // MARK: - Pre-checks

    /// Check if sufficient disk space is available.
    ///
    /// Deliberately fails open: if available space cannot be read (common on
    /// network volumes) this returns `true` rather than blocking the user.
    func checkDiskSpace(items: [MediaItem], settings: CompressionSettings) -> Bool {
        let outputDir = settings.outputDirectoryURL ?? items.first?.url.deletingLastPathComponent()
        guard let dir = outputDir,
              let available = FileService.availableDiskSpace(at: dir) else { return true }
        let totalInputSize = items.reduce(Int64(0)) { $0 + $1.fileSize }
        return available > totalInputSize
    }

    // MARK: - Batch

    func startBatch(items: [MediaItem], settings: CompressionSettings) async {
        tasks = items.map { ProcessingTask(mediaItem: $0) }

        let units = zip(tasks.indices, tasks).map { index, task in
            makeUnit(for: task, at: index, settings: settings)
        }

        await runner.run(
            units: units,
            configuration: .init(
                maxConcurrencyOverride: settings.maxConcurrency,
                memoryBudgetMB: settings.effectiveMemoryMB,
                activityReason: "Jetiny batch processing"
            )
        )
    }

    func cancel() {
        runner.cancel()
        // Mark everything not yet started so the list reflects reality immediately,
        // rather than only once the runner drains.
        for task in tasks where task.status.isPending {
            task.status = .cancelled
        }
        for work in running.values { work.cancel() }
    }

    // MARK: - Unit construction

    private func makeUnit(
        for task: ProcessingTask,
        at index: Int,
        settings: CompressionSettings
    ) -> BatchUnit {
        let item = task.mediaItem
        let processor = processors.first { $0.canHandle(item, settings: settings) }
        let cost = processor?.cost(for: item, settings: settings) ?? .light

        return BatchUnit(id: task.id, cost: cost) { [weak self] in
            guard let self else { return .skipped }
            return await self.process(task, using: processor, settings: settings)
        }
    }

    private func process(
        _ task: ProcessingTask,
        using processor: (any MediaProcessor)?,
        settings: CompressionSettings
    ) async -> BatchUnitOutcome {
        // Cancelled between scheduling and starting.
        if runner.isCancellationRequested {
            task.status = .cancelled
            return .skipped
        }

        // An iCloud placeholder has no local bytes to read.
        if FileService.isCloudFileNotDownloaded(task.mediaItem.url) {
            task.status = .failed(reason: .cloudFileNotDownloaded)
            return .failed
        }

        guard let processor else {
            task.status = .failed(reason: .unsupportedOutputFormat)
            return .failed
        }

        task.status = .processing(progress: 0.0)

        let work = Task {
            try await processor.process(task.mediaItem, settings: settings) { value in
                Task { @MainActor in
                    Self.advanceProgress(of: task, to: value)
                }
            }
        }
        running[task.id] = work
        defer { running[task.id] = nil }

        do {
            let result = try await work.value
            task.status = .completed(result: result)
            return .succeeded
        } catch is CancellationError {
            task.status = .cancelled
            return .skipped
        } catch {
            // Preserve our own cases; wrap anything from the system or a dependency.
            task.status = .failed(reason: .wrapping(error))
            return .failed
        }
    }

    /// Apply a progress value, ignoring regressions.
    ///
    /// Each callback hops to the main actor in its own `Task`, so callbacks can
    /// land out of order and the bar would visibly jump backwards. Dropping
    /// regressions is enough to keep it monotonic; serialising the callbacks
    /// properly would need an `AsyncStream` for no visible benefit.
    private static func advanceProgress(of task: ProcessingTask, to value: Double) {
        if case .processing(let current) = task.status, value <= current { return }
        // Do not resurrect a task that already reached a terminal state.
        guard task.status.isPending || task.status.isProcessing else { return }
        task.status = .processing(progress: value)
    }

    // MARK: - Results

    /// Conversions that succeeded but do not hold the whole source.
    ///
    /// A readout, not a failure: the produced GIF is valid and usable, and the
    /// limits that cut it short are memory protection worth keeping. What was
    /// missing was any way to find out — the batch reported these exactly like
    /// a complete conversion.
    var incompleteAnimationCount: Int {
        tasks.filter { $0.result?.frameCoverage?.isComplete == false }.count
    }

    /// Total bytes saved across all completed tasks
    var totalSavedBytes: Int64 {
        tasks.compactMap { $0.result?.savedBytes }.reduce(0, +)
    }

    /// Total original size across all completed tasks
    var totalOriginalSize: Int64 {
        tasks.compactMap { $0.result?.originalSize }.reduce(0, +)
    }

    /// Total compressed size across all completed tasks
    var totalCompressedSize: Int64 {
        tasks.compactMap { $0.result?.compressedSize }.reduce(0, +)
    }
}
