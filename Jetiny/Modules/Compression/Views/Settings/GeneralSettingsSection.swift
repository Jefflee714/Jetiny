import SwiftUI

/// This module's persisted preferences.
struct GeneralSettingsSection: View {
    @State private var preferences = CompressionPreferences.shared

    var body: some View {
        @Bindable var prefs = preferences


        // General settings
        GroupBox("一般設定") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("完成後自動移除已處理的檔案", isOn: $prefs.autoRemoveCompleted)
                    .toggleStyle(.checkbox)

                if prefs.autoRemoveCompleted {
                    Toggle("保留失敗的項目", isOn: $prefs.keepFailedItems)
                        .toggleStyle(.checkbox)
                        .padding(.leading, 20)
                }

                Toggle("不顯示大圖片（>30MP）警告", isOn: $prefs.disableLargeImageWarning)
                    .toggleStyle(.checkbox)
            }
            .padding(8)
        }
    }
}
