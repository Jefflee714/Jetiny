import SwiftUI

@Observable
final class LanguageManager {
    static let shared = LanguageManager()

    private static let storageKey = "AppLanguage"

    var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.storageValue, forKey: Self.storageKey)
        }
    }

    var locale: Locale { language.resolvedLocale }

    /// The languages this build actually ships, read from the bundle rather than
    /// hardcoded. Adding a translation to the String Catalog is enough to make a
    /// language appear in the menu — no code change needed.
    static var available: [AppLanguage] {
        let shipped = Bundle.main.localizations
            .filter { $0 != "Base" }
            .sorted()
            .map { AppLanguage.explicit($0) }
        return [.system] + shipped
    }

    private init() {
        // No stored preference means a fresh install: follow the system, and keep
        // following it. Deliberately does not resolve to a concrete code here —
        // that is what broke "follow the system" before.
        if let stored = UserDefaults.standard.string(forKey: Self.storageKey) {
            language = AppLanguage(storageValue: stored)
        } else {
            language = .system
        }
    }
}

/// Localized string using the app's current language setting
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, locale: LanguageManager.shared.locale)
}
