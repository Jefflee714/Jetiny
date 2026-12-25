import Foundation

/// This module's persisted user preferences.
///
/// Separate from `CompressionSettings` on purpose. These used to live inside that
/// struct with `didSet` blocks writing straight to `UserDefaults.standard`, which
/// had two problems:
///
/// 1. The struct declared `Sendable` value semantics while holding global mutable
///    state — any copy that mutated one of these fields changed global preferences.
/// 2. It was the obvious place to keep adding to, and a settings struct that grows
///    without a boundary is exactly where "change A, break B" comes from.
///
/// They then spent a while in a shared `Core/Preferences/AppPreferences` on the
/// theory that they were cross-module. They were not: all three are compression
/// concepts — the >30MP warning most obviously — and no other module ever read
/// them. Core holding one module's domain state is the same coupling in a worse
/// place, so they came back here. If a genuinely cross-module preference ever
/// shows up, that is the moment to build a shared home for it, not before.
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
