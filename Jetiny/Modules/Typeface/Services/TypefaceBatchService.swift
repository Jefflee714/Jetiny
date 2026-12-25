import Foundation

/// Runs a batch of conversions and keeps the state the interface shows.
///
/// Scheduling, throttling, sleep prevention and counting are the runner's; this
/// adds progress inside a file and stopping in the middle of one.
@Observable
@MainActor
final class TypefaceBatchService {

    private(set) var tasks: [TypefaceTask] = []

    private let runner = BatchRunner()

    /// What is being converted right now, to be able to stop it. Cancelling
    /// otherwise only keeps the rest from starting, and a large font can take
    /// longer than anyone waits after pressing Cancel. Stopping is safe at any
    /// point: nothing reaches the user's folder before it is complete.
    @ObservationIgnored
    private var running: [UUID: Task<Result<TypefaceConverter.Outcome, TypefaceFailure>, Never>] = [:]

    /// Fonts above this size run at most two at a time: packing them takes many
    /// times their size in memory.
    private static let heavySize = 1024 * 1024

    private static var memoryBudgetMB: Int {
        let systemRAM = ProcessInfo.processInfo.physicalMemory
        return max(200, Int(systemRAM / (1024 * 1024)) / 20)
    }

    // MARK: - Observable surface

    var isProcessing: Bool { runner.isRunning }
    /// Asked to stop, but not there yet: a large font is packed in long steps, and
    /// it can only stop between them.
    var isCancelling: Bool { runner.isRunning && runner.isCancellationRequested }
    var completedCount: Int { runner.succeededCount }
    var failedCount: Int { runner.failedCount }
    var totalCount: Int { runner.totalCount }

    var overallProgress: Double {
        guard !tasks.isEmpty else { return 0 }
        return tasks.reduce(0) { $0 + $1.fraction } / Double(tasks.count)
    }

    var cancelledCount: Int { tasks.filter { $0.status == .cancelled }.count }
    var alreadyInFormatCount: Int { tasks.filter { $0.status == .alreadyInFormat }.count }
    var failedTasks: [TypefaceTask] { tasks.filter { $0.failure != nil } }
    var outputURLs: [URL] { tasks.compactMap { $0.result?.outputURL } }

    // MARK: - Batch

    func startBatch(items: [TypefaceItem], settings: TypefaceSettings) async {
        tasks = items.flatMap { item in
            settings.orderedFormats.map { TypefaceTask(item: item, format: $0) }
        }
        let units = tasks.map { task in
            BatchUnit(id: task.id, cost: task.item.fileSize > Self.heavySize ? .heavy : .light) { [weak self] in
                guard let self else { return .skipped }
                return await self.convert(task, outputDirectory: settings.outputDirectoryURL)
            }
        }
        await runner.run(
            units: units,
            configuration: .init(memoryBudgetMB: Self.memoryBudgetMB, activityReason: "Jetiny font batch")
        )
    }

    func cancel() {
        runner.cancel()
        for task in tasks where task.status == .pending { finish(task, .cancelled) }
        for work in running.values { work.cancel() }
    }

    // MARK: - One conversion

    private func convert(_ task: TypefaceTask, outputDirectory: URL?) async -> BatchUnitOutcome {
        if runner.isCancellationRequested {
            finish(task, .cancelled)
            return .skipped
        }
        task.status = .working

        let source = task.item.url, format = task.format
        let work = Task.detached(priority: .userInitiated) { () -> Result<TypefaceConverter.Outcome, TypefaceFailure> in
            do {
                return .success(try TypefaceConverter.convert(source, to: format, outputDirectory: outputDirectory) { fraction in
                    Task { @MainActor in task.fraction = max(task.fraction, fraction) }
                })
            } catch {
                return .failure(TypefaceFailure.wrapping(error))
            }
        }
        running[task.id] = work
        let outcome = await work.value
        running[task.id] = nil

        switch outcome {
        case .success(.written(let result)):
            finish(task, .done(result))
            return .succeeded
        case .success(.alreadyInFormat):
            finish(task, .alreadyInFormat)
            return .skipped
        case .failure(.cancelled):
            finish(task, .cancelled)
            return .skipped
        case .failure(let failure):
            finish(task, .failed(failure))
            return .failed
        }
    }

    private func finish(_ task: TypefaceTask, _ status: TypefaceTaskStatus) {
        task.status = status
        task.fraction = 1
    }
}
