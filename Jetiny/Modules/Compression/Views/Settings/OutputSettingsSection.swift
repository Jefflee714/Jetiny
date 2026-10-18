import SwiftUI

/// Where processed files are written.
struct OutputSettingsSection: View {
    @Environment(CompressionViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM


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
