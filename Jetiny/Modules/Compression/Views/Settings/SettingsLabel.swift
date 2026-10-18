import SwiftUI

extension View {
    /// The leading label column in a settings row.
    ///
    /// Every settings row used to write `.settingsLabel()`
    /// inline — 26 copies of the same magic number. They are now one place.
    ///
    /// **This is where the localization fix goes.** German runs roughly 1.5×
    /// longer than Chinese (`輸出格式` → `Ausgabeformat`) and will truncate at a
    /// fixed 80pt. Switching this to a `Grid` column or a measured width fixes
    /// every row at once — which is the entire point of extracting it before any
    /// new language ships, rather than discovering it mid-translation.
    ///
    /// Deliberately still a fixed width: changing it is a visual change that has
    /// to be looked at, not inferred.
    func settingsLabel() -> some View {
        frame(width: 80, alignment: .leading)
    }
}
