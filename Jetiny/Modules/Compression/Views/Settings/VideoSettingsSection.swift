import SwiftUI

/// Output format, quality, frame rate and size for everything that moves: videos
/// and animated images share one set of animation settings.
struct VideoSettingsSection: View {
    @Environment(CompressionViewModel.self) private var appVM

    var body: some View {
        @Bindable var vm = appVM


        // Only when something animated is present
        if appVM.hasVideos || appVM.hasAnimations {
            GroupBox("影片與動態圖片") {
                VStack(alignment: .leading, spacing: 14) {
                    // Animation output format
                    HStack {
                        Text("輸出格式")
                            .settingsLabel()
                        Picker("", selection: $vm.settings.outputVideoFormat) {
                            ForEach(OutputVideoFormat.allCases) { format in
                                Text(format.rawValue).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    // Quality (animated WebP is lossy; GIF has no quality setting)
                    if appVM.settings.outputVideoFormat == .animatedWebP {
                        HStack {
                            Text("品質")
                                .settingsLabel()
                            Slider(value: $vm.settings.animationQuality, in: 1...100, step: 1)
                            Text("\(Int(appVM.settings.animationQuality))%")
                                .frame(width: 40, alignment: .trailing)
                                .monospacedDigit()
                        }
                    }

                    // Animated images keep their own timing; the frame rate only
                    // decides how densely a video is sampled.
                    if appVM.hasAnimations {
                        HStack(spacing: 4) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                            Text("動態圖片保留原本每一幀的時間，幀率只套用在影片")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Frame rate
                    if appVM.hasVideos {
                        HStack {
                            Text("幀率")
                                .settingsLabel()
                            Slider(value: $vm.settings.frameRate, in: 1...30, step: 1)
                            Text("\(Int(appVM.settings.frameRate)) fps")
                                .frame(width: 50, alignment: .trailing)
                                .monospacedDigit()
                        }
                    }

                    // High frame rate warning
                    if appVM.hasVideos && appVM.settings.frameRate >= 20 {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                            Text("高幀率 GIF 會產生超大檔案並佔用大量記憶體")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Video max width
                    HStack {
                        Text("最大寬度")
                            .settingsLabel()
                        TextField("不限制", value: $vm.settings.videoMaxWidth, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .onChange(of: appVM.settings.videoMaxWidth) { _, newValue in
                                if let v = newValue, v <= 0 {
                                    appVM.settings.videoMaxWidth = nil
                                }
                            }
                        Text("px")
                            .foregroundStyle(.secondary)
                        if appVM.settings.videoMaxWidth != nil {
                            Button("清除") {
                                appVM.settings.videoMaxWidth = nil
                            }
                            .font(.caption)
                        }
                    }
                }
                .padding(8)
            }
        }
    }
}
