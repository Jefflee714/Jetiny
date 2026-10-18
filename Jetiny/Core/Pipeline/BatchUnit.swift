import Foundation

/// How expensive one unit of work is, as declared by whoever created it.
///
/// The runner uses this to pick a concurrency limit. It deliberately does not
/// inspect the work itself — a module knows its own costs (image dimensions, bit
/// depth, codec) and the runner should not have to learn about any of that.
enum ProcessingCost: Sendable {
    /// Cheap enough to run several at once.
    case light
    /// Heavy on memory; run only a couple in parallel.
    case heavy
    /// Must run alone. For work a module declares as unable to share the machine
    /// with anything else — typically because one item on its own can approach
    /// the whole memory budget.
    case exclusive
}

/// The outcome of one unit, as reported back to the runner.
///
/// The runner only counts these. The payload — the produced file, its size, the
/// specific failure — stays inside the module.
enum BatchUnitOutcome: Sendable {
    case succeeded
    case failed
    /// Not attempted: cancelled, or the module decided to pass on it.
    case skipped
}

/// One schedulable piece of work.
///
/// `run` is `@MainActor` because that is where the module's observable task state
/// lives. The expensive part happens inside, behind an `await` onto an `actor`, so
/// the main actor is not blocked — the same shape the code had before this
/// abstraction existed.
struct BatchUnit {
    let id: UUID
    let cost: ProcessingCost
    let run: @MainActor () async -> BatchUnitOutcome

    init(id: UUID, cost: ProcessingCost, run: @MainActor @escaping () async -> BatchUnitOutcome) {
        self.id = id
        self.cost = cost
        self.run = run
    }
}
