import Foundation

/// Drives a batch of placements: builds the work units, hands them to the generic
/// `BatchRunner`, and owns the per-file state the UI observes.
///
/// The runner does the scheduling, memory throttling, sleep prevention, progress
/// aggregation and cancellation; none of that is specific to this module and none
/// of it is reimplemented here. What is specific lives here: what one unit costs,
/// what a result contains, what a failure means.
@Observable
@MainActor
final class CanvasBatchService {

    /// Per-file state, in the order the user added the files.
    var tasks: [CanvasTask] = []

    private let runner = BatchRunner()

    /// Every unit is `.light`, and that is an honest declaration rather than an
    /// optimistic one: the source is decoded at working resolution — three times
    /// the output, capped at 4096 — so one unit's peak buffer is bounded no matter
    /// how large the file on disk is. Full-resolution decoding never happens here.
    private static let unitCost: ProcessingCost = .light

    /// Backpressure ceiling, 5% of system RAM with a floor, matching the rest of
    /// the app. The runner pauses scheduling above it rather than failing.
    private static var memoryBudgetMB: Int {
        let systemRAM = ProcessInfo.processInfo.physicalMemory
        return max(200, Int(systemRAM / (1024 * 1024)) / 20)
    }

    // MARK: - Observable surface

    var isProcessing: Bool { runner.isRunning }
    var overallProgress: Double { runner.overallProgress }
    var completedCount: Int { runner.succeededCount }
    var failedCount: Int { runner.failedCount }
    var totalCount: Int { runner.totalCount }

    var cancelledCount: Int { tasks.filter { $0.status == .cancelled }.count }
    var failedTasks: [CanvasTask] { tasks.filter { $0.status.isFailed } }

    /// Where the finished files went, for "show in Finder".
    var firstOutputURL: URL? { tasks.compactMap { $0.result?.outputURL }.first }

    /// Files that were enlarged far enough to look soft. A readout, not a block:
    /// for this use some softness is acceptable, so it is reported, not prevented.
    var heavilyUpscaledCount: Int {
        tasks.filter { $0.result?.isHeavilyUpscaled == true }.count
    }

    // MARK: - Batch

    func startBatch(items: [CanvasItem], settings: CanvasSettings) async {
        tasks = items.map { CanvasTask(item: $0) }

        let units = tasks.map { task in
            BatchUnit(id: task.id, cost: Self.unitCost) { [weak self] in
                guard let self else { return .skipped }
                return await self.place(task, settings: settings)
            }
        }

        await runner.run(
            units: units,
            configuration: .init(
                memoryBudgetMB: Self.memoryBudgetMB,
                activityReason: "Jetiny canvas batch"
            )
        )
    }

    func cancel() {
        runner.cancel()
        // Mark everything not yet started, so the list reflects reality at once
        // rather than only when the runner drains.
        for task in tasks where task.status.isPending {
            task.status = .cancelled
        }
    }

    // MARK: - One image

    private func place(_ task: CanvasTask, settings: CanvasSettings) async -> BatchUnitOutcome {
        // Cancelled between being scheduled and being started.
        if runner.isCancellationRequested {
            task.status = .cancelled
            return .skipped
        }

        task.status = .working

        let source = task.item.url
        let override = task.item.override

        // The whole of the work — decode, scan, draw, encode, write — happens off
        // the main actor. `CanvasRenderer` holds no state, so there is nothing to
        // hand over but the values.
        // The return type is spelled out: a multi-statement closure gets no
        // inference, and the error when it is missing points at the wrong line.
        let outcome = await Task.detached(
            priority: .userInitiated
        ) { () -> Result<CanvasResult, CanvasFailure> in
            do {
                let output = try CanvasRenderer().render(
                    source: source, settings: settings, override: override
                )
                return .success(
                    CanvasResult(
                        outputURL: output.url,
                        byteSize: output.byteSize,
                        scale: output.placement.scale,
                        margins: output.placement.margins
                    )
                )
            } catch {
                return .failure(CanvasFailure.wrapping(error))
            }
        }.value

        switch outcome {
        case .success(let result):
            task.status = .done(result: result)
            return .succeeded
        case .failure(let reason):
            task.status = .failed(reason: reason)
            return .failed
        }
    }
}
