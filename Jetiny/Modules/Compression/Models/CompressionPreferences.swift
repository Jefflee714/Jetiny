import Foundation

/// This module's persisted user preferences.
///
/// Separate from `CompressionSettings` on purpose. These used to live inside that
/// struct with `didSet` blocks writing straight to `UserDefaults.standard`, which
/// had two problems:
///
/// 1. The struct declared `Sendable` value semantics while holding global mutable
///    state — any copy that mutated one of these fields changed global preferences.
/// 2. A settings struct that grows without a boundary makes unrelated settings
///    affect each other.
///
/// They live in this module rather than in `Core/` because all three are
/// compression concepts and no other module reads them.
///
/// **The storage keys are API.** They shipped in 1.0.2; renaming one would
/// silently reset an existing user's preference to the default. Do not change
/// them without a migration.
@Observable
final class CompressionPreferences {
    static let shared = CompressionPreferences()

    private enum Key {
        static let autoRemoveCompleted = "autoRemoveCompleted"
        static let keepFailedItems = "keepFailedItems"
        static let disableLargeImageWarning = "disableLargeImageWarning"
        static let omitOutputSuffix = "omitOutputSuffix"
    }

    /// Remove finished items from the list once a batch is dismissed. Default off.
    var autoRemoveCompleted: Bool {
        didSet { UserDefaults.standard.set(autoRemoveCompleted, forKey: Key.autoRemoveCompleted) }
    }

    /// When auto-removing, keep the items that failed so the user can see them.
    /// Default **on** — losing the record of a failure is worse than a longer list.
    var keepFailedItems: Bool {
        didSet { UserDefaults.standard.set(keepFailedItems, forKey: Key.keepFailedItems) }
    }

    /// Suppress the >30MP warning. Default off.
    var disableLargeImageWarning: Bool {
        didSet {
            UserDefaults.standard.set(disableLargeImageWarning, forKey: Key.disableLargeImageWarning)
        }
    }

    /// Name results after the source alone, without `_jetiny`. Default off.
    var omitOutputSuffix: Bool {
        didSet { UserDefaults.standard.set(omitOutputSuffix, forKey: Key.omitOutputSuffix) }
    }

    private init() {
        let defaults = UserDefaults.standard
        autoRemoveCompleted = defaults.bool(forKey: Key.autoRemoveCompleted)
        // `bool(forKey:)` returns false for a missing key, so an absent value has
        // to be distinguished from a stored `false` to honour the `true` default.
        keepFailedItems = defaults.object(forKey: Key.keepFailedItems) != nil
            ? defaults.bool(forKey: Key.keepFailedItems)
            : true
        disableLargeImageWarning = defaults.bool(forKey: Key.disableLargeImageWarning)
        omitOutputSuffix = defaults.bool(forKey: Key.omitOutputSuffix)
    }
}
