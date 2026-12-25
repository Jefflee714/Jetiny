import Foundation

/// Runs a batch of `BatchUnit`s with a concurrency limit, memory throttling,
/// sleep prevention, progress aggregation, and cancellation.
///
/// Knows nothing about images, videos, files, or settings. Everything
/// domain-specific lives in the unit's `run` closure, which is why adding a new
/// kind of work needs no change here.
@Observable
@MainActor
final class BatchRunner {

    // MARK: Observable state

    private(set) var isRunning = false
    private(set) var totalCount = 0
    private(set) var succeededCount = 0
    private(set) var failedCount = 0
    private(set) var skippedCount = 0

    /// Terminal units over total. Reaches 1.0 even when a run is cancelled,
    /// because skipped units are terminal too.
    private(set) var overallProgress: Double = 0.0

    /// Whether `cancel()` has been called for the current run.
    private(set) var isCancellationRequested = false

    private var activityToken: NSObjectProtocol?

    // MARK: Configuration

    struct Configuration {
        /// 0 or less means "decide from the units' declared costs". Does not lift
        /// `.exclusive`: a batch holding such a unit still runs one at a time.
        var maxConcurrencyOverride: Int = 0
        /// Pause briefly before scheduling more work once the process uses more than this.
        var memoryBudgetMB: Int
        /// Shown to the system in Activity Monitor's energy tab.
        var activityReason: String

        init(maxConcurrencyOverride: Int = 0, memoryBudgetMB: Int, activityReason: String) {
            self.maxConcurrencyOverride = maxConcurrencyOverride
            self.memoryBudgetMB = memoryBudgetMB
            self.activityReason = activityReason
        }
    }

    /// How long to back off when over the memory budget.
    private static let throttlePause = Duration.milliseconds(500)

    // MARK: Run

    func run(units: [BatchUnit], configuration: Configuration) async {
        reset(totalCount: units.count)
        guard !units.isEmpty else { return }

        isRunning = true
        beginActivity(reason: configuration.activityReason)
        defer {
            endActivity()
            isRunning = false
        }

        let concurrency = min(
            Self.concurrencyLimit(for: units, override: configuration.maxConcurrencyOverride),
            units.count
        )
        let memoryBudget = Double(configuration.memoryBudgetMB)

        await withTaskGroup(of: Void.self) { group in
            var next = 0

            func schedule(_ index: Int) {
                group.addTask { @MainActor [weak self] in
                    guard let self else { return }
                    let outcome = await units[index].run()
                    self.record(outcome)
                }
            }

            for _ in 0..<concurrency {
                schedule(next)
                next += 1
            }

            for await _ in group {
                guard next < units.count else { continue }

                if isCancellationRequested {
                    // Do not start anything else. Everything remaining is terminal.
                    let remaining = units.count - next
                    next = units.count
                    skippedCount += remaining
                    updateProgress()
                    continue
                }

                // Best-effort backpressure. `usedMB()` returns 0 when it cannot be
                // read, in which case we simply do not throttle.
                if ProcessMemory.usedMB() > memoryBudget {
                    try? await Task.sleep(for: Self.throttlePause)
                }

                schedule(next)
                next += 1
            }
        }
    }

    /// Stop scheduling new work. Units already in flight are allowed to finish —
    /// interrupting a write mid-way is more dangerous than letting it complete.
    func cancel() {
        isCancellationRequested = true
    }

    // MARK: - Internals

    private func reset(totalCount: Int) {
        self.totalCount = totalCount
        succeededCount = 0
        failedCount = 0
        skippedCount = 0
        overallProgress = 0.0
        isCancellationRequested = false
    }

    private func record(_ outcome: BatchUnitOutcome) {
        switch outcome {
        case .succeeded: succeededCount += 1
        case .failed:    failedCount += 1
        case .skipped:   skippedCount += 1
        }
        updateProgress()
    }

    private func updateProgress() {
        let finished = succeededCount + failedCount + skippedCount
        overallProgress = Double(finished) / Double(max(totalCount, 1))
    }

    /// Any `.exclusive` unit → 1, whatever the override says: "must run alone" is
    /// about not running out of memory, not a default to be tuned. Otherwise the
    /// override if there is one, else any `.heavy` unit → 2, else 4.
    private static func concurrencyLimit(for units: [BatchUnit], override: Int) -> Int {
        if units.contains(where: { $0.cost == .exclusive }) { return 1 }
        if override > 0 { return override }
        if units.contains(where: { $0.cost == .heavy }) { return 2 }
        return 4
    }

    private func beginActivity(reason: String) {
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: reason
        )
    }

    private func endActivity() {
        guard let token = activityToken else { return }
        ProcessInfo.processInfo.endActivity(token)
        activityToken = nil
    }
}
