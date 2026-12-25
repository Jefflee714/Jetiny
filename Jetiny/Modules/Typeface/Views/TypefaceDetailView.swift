import SwiftUI

struct TypefaceDetailView: View {
    @Environment(TypefaceViewModel.self) private var fontVM

    var body: some View {
        if fontVM.items.isEmpty {
            ContentUnavailableView {
                Label {
                    Text("尚未加入字體")
                } icon: {
                    TypefaceSymbol()
                }
            } description: {
                Text("拖放字體到左側，或使用選單開啟檔案")
            }
        } else {
            ScrollView {
                VStack(spacing: 20) {
                    formats
                    destination
                }
                .padding(20)
            }
        }
    }

    // MARK: Formats

    private var formats: some View {
        GroupBox("輸出格式") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(TypefaceFormat.allCases) { format in
                    Toggle(isOn: isChosen(format)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: format.name)
                            Text(purpose(of: format))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }

                Label(
                    fontVM.settings.formats.isEmpty ? "請至少選一種格式" : "每勾一種格式，每個字體就多一個檔",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(fontVM.settings.formats.isEmpty ? .orange : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private func purpose(of format: TypefaceFormat) -> LocalizedStringKey {
        switch format {
        case .woff2:   "網頁用，檔案最小，現在的瀏覽器都支援"
        case .woff:    "網頁用，給很舊的瀏覽器"
        case .desktop: "還原成可以安裝的字體，類型照字體原本的"
        }
    }

    private func isChosen(_ format: TypefaceFormat) -> Binding<Bool> {
        Binding {
            fontVM.settings.formats.contains(format)
        } set: { isOn in
            if isOn {
                fontVM.settings.formats.insert(format)
            } else {
                fontVM.settings.formats.remove(format)
            }
        }
    }

    // MARK: Destination

    private var destination: some View {
        GroupBox("輸出位置") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let directory = fontVM.settings.outputDirectoryURL {
                        Text(directory.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("清除") { fontVM.settings.outputDirectoryURL = nil }
                            .font(.caption)
                    } else {
                        Text("與原始檔案相同")
                    }
                    Button("選擇...") { fontVM.selectOutputDirectory() }
                }
                Text("檔名跟原檔一樣，只換副檔名；已經有同名檔案時會加上編號")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }
}
