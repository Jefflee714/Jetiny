import SwiftUI

/// Memory budget and concurrency overrides.
struct PerformanceSettingsSection: View {
    @Environment(CompressionViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM

        // Performance settings
        GroupBox("效能設定") {
            VStack(alignment: .leading, spacing: 14) {
                // Memory limit
                HStack {
                    Text("記憶體")
                        .settingsLabel()
                    Slider(
                        value: Binding(
                            get: { Double(appVM.settings.maxMemoryMB) },
                            set: { appVM.settings.maxMemoryMB = Int($0) }
                        ),
                        in: 0...2000,
                        step: 100
                    )
                    if appVM.settings.maxMemoryMB == 0 {
                        Text("自動 (\(appVM.settings.effectiveMemoryMB) MB)")
                            .frame(width: 120, alignment: .trailing)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(appVM.settings.maxMemoryMB) MB")
                            .frame(width: 120, alignment: .trailing)
                            .monospacedDigit()
                    }
                }

                // Max concurrency
                HStack {
                    Text("並發數")
                        .settingsLabel()
                    Slider(
                        value: Binding(
                            get: { Double(appVM.settings.maxConcurrency) },
                            set: { appVM.settings.maxConcurrency = Int($0) }
                        ),
                        in: 0...8,
                        step: 1
                    )
                    if appVM.settings.maxConcurrency == 0 {
                        Text("自動")
                            .frame(width: 120, alignment: .trailing)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(appVM.settings.maxConcurrency)")
                            .frame(width: 120, alignment: .trailing)
                            .monospacedDigit()
                    }
                }
            }
            .padding(8)
        }
    }
}
