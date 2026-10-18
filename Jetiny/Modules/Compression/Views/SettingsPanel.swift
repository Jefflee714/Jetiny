import SwiftUI

/// Composes the compression settings sections.
///
/// Was a single 632-line `body` holding every group plus the watermark preview's
/// task management. Each section is now its own view that owns whatever state it
/// needs, so changing the watermark UI cannot disturb the image settings above it.
///
/// Sections decide their own visibility — `SettingsPanel` does not gate them.
struct SettingsPanel: View {
    var body: some View {
        ImageSettingsSection()
        WatermarkSettingsSection()
        VideoSettingsSection()
        PerformanceSettingsSection()
        OutputSettingsSection()
        GeneralSettingsSection()
    }
}
