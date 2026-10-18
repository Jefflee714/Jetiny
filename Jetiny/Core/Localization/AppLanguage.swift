import Foundation

/// The user's language preference.
///
/// `.system` is a *state*, not an initial value. The previous implementation
/// resolved the system language into a concrete code at first launch and stored
/// that, so a user who later changed their macOS language saw no change in
/// Jetiny. Keeping `.system` un-resolved is what makes "follow the system"
/// actually follow it.
enum AppLanguage: Hashable, Sendable {
    case system
    case explicit(String)

    /// Reserved persisted value. No language code collides with it.
    private static let systemStorageValue = "system"

    var storageValue: String {
        switch self {
        case .system: Self.systemStorageValue
        case .explicit(let code): code
        }
    }

    /// Reads a persisted value. Values written by earlier versions were bare
    /// language codes (`"zh-Hant"`, `"en"`), which map to `.explicit` — so an
    /// existing preference keeps working with no migration.
    init(storageValue: String) {
        self = storageValue == Self.systemStorageValue ? .system : .explicit(storageValue)
    }

    /// The locale to apply.
    ///
    /// For `.system` this consults `Bundle.main.preferredLocalizations`, which
    /// resolves the user's language preference list against the localizations the
    /// app actually ships — including region variants and script differences.
    /// Doing it by hand (the old `hasPrefix("zh")` check) mistook Simplified
    /// Chinese users for Traditional Chinese.
    var resolvedLocale: Locale {
        switch self {
        case .system:
            Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        case .explicit(let code):
            Locale(identifier: code)
        }
    }

    /// Name shown in the language menu. Explicit languages are named in
    /// themselves — 日本語, Deutsch, 한국어 — which is what users expect to look for.
    var displayName: String {
        switch self {
        case .system:
            L("跟隨系統設定")
        case .explicit(let code):
            Locale(identifier: code).localizedString(forIdentifier: code) ?? code
        }
    }
}
