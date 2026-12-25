import Testing
import Foundation
@testable import Jetiny

/// Tests for the generic batch scheduler.
///
/// These are the first tests that cover concurrency behaviour rather than pure
/// value logic. They assert on counts and observed parallelism, not on timing,
/// so they do not become flaky on a loaded machine.
@MainActor
struct BatchRunnerTests {

    private func config(
        concurrency: Int = 0,
        memoryBudgetMB: Int = 1_000_000   // effectively never throttle
    ) -> BatchRunner.Configuration {
        .init(
            maxConcurrencyOverride: concurrency,
            memoryBudgetMB: memoryBudgetMB,
            activityReason: "BatchRunnerTests"
        )
    }

    private func unit(
        cost: ProcessingCost = .light,
        _ body: @MainActor @escaping () async -> BatchUnitOutcome
    ) -> BatchUnit {
        BatchUnit(id: UUID(), cost: cost, run: body)
    }

    // MARK: - Counting

    @Test("Every unit runs and outcomes are counted")
    func allUnitsRunAndAreCounted() async {
        let runner = BatchRunner()
        var ran = 0

        let units = (0..<10).map { index in
            unit {
                ran += 1
                return index % 3 == 0 ? .failed : .succeeded
            }
        }

        await runner.run(units: units, configuration: config())

        #expect(ran == 10)
        #expect(runner.totalCount == 10)
        #expect(runner.succeededCount + runner.failedCount == 10)
        #expect(runner.failedCount == 4)   // indices 0, 3, 6, 9
        #expect(runner.overallProgress == 1.0)
    }

    @Test("Progress reaches exactly 1.0 when everything is terminal")
    func progressCompletes() async {
        let runner = BatchRunner()
        let units = (0..<7).map { _ in unit { .succeeded } }

        await runner.run(units: units, configuration: config())

        #expect(runner.overallProgress == 1.0)
    }

    @Test("An empty batch does not run and leaves progress at zero")
    func emptyBatchIsSafe() async {
        let runner = BatchRunner()

        await runner.run(units: [], configuration: config())

        #expect(runner.totalCount == 0)
        #expect(!runner.isRunning)
        #expect(runner.overallProgress == 0.0)
    }

    @Test("A second run resets the counts from the first")
    func secondRunResetsCounts() async {
        let runner = BatchRunner()

        await runner.run(units: (0..<5).map { _ in unit { .failed } }, configuration: config())
        #expect(runner.failedCount == 5)

        await runner.run(units: (0..<2).map { _ in unit { .succeeded } }, configuration: config())

        #expect(runner.totalCount == 2)
        #expect(runner.succeededCount == 2)
        #expect(runner.failedCount == 0)
    }

    // MARK: - Concurrency limit

    @Test("Explicit concurrency override is respected")
    func concurrencyOverrideRespected() async {
        let runner = BatchRunner()
        var active = 0
        var peak = 0

        let units = (0..<12).map { _ in
            unit {
                active += 1
                peak = max(peak, active)
                await Task.yield()
                active -= 1
                return .succeeded
            }
        }

        await runner.run(units: units, configuration: config(concurrency: 3))

        #expect(peak <= 3, "peak concurrency was \(peak), expected at most 3")
    }

    @Test("An exclusive unit forces the whole batch to run one at a time")
    func exclusiveCostSerialises() async {
        let runner = BatchRunner()
        var active = 0
        var peak = 0

        func probe(_ cost: ProcessingCost) -> BatchUnit {
            unit(cost: cost) {
                active += 1
                peak = max(peak, active)
                await Task.yield()
                active -= 1
                return .succeeded
            }
        }

        // One RAW-equivalent among otherwise cheap work: everything serialises,
        // matching the pre-refactor rule that RAW is never processed in parallel.
        var units = (0..<8).map { _ in probe(.light) }
        units.insert(probe(.exclusive), at: 4)

        await runner.run(units: units, configuration: config())

        #expect(peak == 1, "peak concurrency was \(peak), expected 1")
    }

    @Test("An explicit concurrency override does not lift an exclusive unit")
    func overrideDoesNotLiftExclusive() async {
        let runner = BatchRunner()
        var active = 0
        var peak = 0

        func probe(_ cost: ProcessingCost) -> BatchUnit {
            unit(cost: cost) {
                active += 1
                peak = max(peak, active)
                await Task.yield()
                active -= 1
                return .succeeded
            }
        }

        var units = (0..<8).map { _ in probe(.light) }
        units.insert(probe(.exclusive), at: 4)

        await runner.run(units: units, configuration: config(concurrency: 4))

        #expect(peak == 1, "peak concurrency was \(peak), expected 1")
    }

    @Test("A heavy unit caps concurrency at two")
    func heavyCostCapsConcurrency() async {
        let runner = BatchRunner()
        var active = 0
        var peak = 0

        func probe(_ cost: ProcessingCost) -> BatchUnit {
            unit(cost: cost) {
                active += 1
                peak = max(peak, active)
                await Task.yield()
                active -= 1
                return .succeeded
            }
        }

        var units = (0..<8).map { _ in probe(.light) }
        units.insert(probe(.heavy), at: 2)

        await runner.run(units: units, configuration: config())

        #expect(peak <= 2, "peak concurrency was \(peak), expected at most 2")
    }

    @Test("Concurrency never exceeds the number of units")
    func concurrencyClampedToUnitCount() async {
        let runner = BatchRunner()
        var active = 0
        var peak = 0

        let units = (0..<2).map { _ in
            unit {
                active += 1
                peak = max(peak, active)
                await Task.yield()
                active -= 1
                return .succeeded
            }
        }

        await runner.run(units: units, configuration: config(concurrency: 16))

        #expect(peak <= 2)
    }

    // MARK: - Cancellation

    @Test("Cancelling stops new work and still reaches full progress")
    func cancellationStopsSchedulingAndCompletesProgress() async {
        let runner = BatchRunner()
        var ran = 0

        let units = (0..<20).map { index in
            unit {
                ran += 1
                if index == 2 { runner.cancel() }
                return .succeeded
            }
        }

        await runner.run(units: units, configuration: config(concurrency: 1))

        #expect(ran < 20, "cancellation should have prevented some units from running")
        #expect(runner.skippedCount > 0)
        #expect(runner.succeededCount + runner.failedCount + runner.skippedCount == 20)
        #expect(runner.overallProgress == 1.0, "cancelled batches must still settle at 1.0")
    }

    @Test("Cancellation state is cleared for the next run")
    func cancellationDoesNotLeakIntoNextRun() async {
        let runner = BatchRunner()

        let first = (0..<6).map { index in
            unit { index == 0 ? { runner.cancel(); return .succeeded }() : .succeeded }
        }
        await runner.run(units: first, configuration: config(concurrency: 1))
        #expect(runner.isCancellationRequested)

        var ran = 0
        await runner.run(
            units: (0..<4).map { _ in unit { ran += 1; return .succeeded } },
            configuration: config()
        )

        #expect(!runner.isCancellationRequested)
        #expect(ran == 4, "the second run must not inherit the first run's cancellation")
    }

    // MARK: - Lifecycle

    @Test("isRunning is false once the batch settles")
    func isRunningClearedAfterRun() async {
        let runner = BatchRunner()

        await runner.run(units: (0..<3).map { _ in unit { .succeeded } }, configuration: config())

        #expect(!runner.isRunning)
    }
}
