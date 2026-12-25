import SwiftUI

/// Where processed files are written.
struct OutputSettingsSection: View {
    @Environment(CompressionViewModel.self) private var appVM
    @State private var preferences = CompressionPreferences.shared

    var body: some View {
        @Bindable var vm = appVM
        @Bindable var prefs = preferences

        // Output settings
        GroupBox("輸出設定") {
            VStack(alignment: .leading, spacing: 14) {
                // Output directory
                HStack {
                    Text("輸出路徑")
                        .settingsLabel()
                    if let dir = appVM.settings.outputDirectoryURL {
                        Text(dir.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("清除") {
                            appVM.settings.outputDirectoryURL = nil
                        }
                        .font(.caption)
                    } else {
                        Text("與原始檔案相同")
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button("選擇...") {
                        appVM.selectOutputDirectory()
                    }
                }

                // Output name
                HStack(alignment: .firstTextBaseline) {
                    Text("輸出檔名")
                        .settingsLabel()
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("不加 _jetiny 後綴", isOn: $prefs.omitOutputSuffix)
                            .toggleStyle(.checkbox)
                        if prefs.omitOutputSuffix {
                            Text("遇到同名檔案會自動編號，不會覆蓋")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // File count summary
                HStack {
                    Text("檔案數")
                        .settingsLabel()
                    let imageCount = appVM.mediaItems.filter { $0.mediaType == .image }.count
                    let videoCount = appVM.mediaItems.filter { $0.mediaType == .video }.count
                    let animationCount = appVM.mediaItems.filter { $0.mediaType == .animation }.count
                    if imageCount > 0 {
                        Text("\(imageCount) 張圖片")
                            .foregroundStyle(.secondary)
                    }
                    if animationCount > 0 {
                        Text("\(animationCount) 個動態圖片")
                            .foregroundStyle(.secondary)
                    }
                    if videoCount > 0 {
                        Text("\(videoCount) 個影片")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
        }
    }
}
