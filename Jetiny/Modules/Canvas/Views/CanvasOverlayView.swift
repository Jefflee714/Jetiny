import SwiftUI

struct CanvasOverlayView: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()

            if appVM.batchService.isProcessing {
                CanvasProgressPanel()
            } else {
                CanvasResultsPanel()
            }
        }
    }
}

// MARK: - Progress

private struct CanvasProgressPanel: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        let service = appVM.batchService

        VStack(spacing: 20) {
            Text("排版中...")
                .font(.title2)
                .fontWeight(.medium)

            if let current = service.tasks.first(where: { $0.status.isWorking }) {
                Text(current.item.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            ProgressView(value: service.overallProgress)
                .progressViewStyle(.linear)
                .frame(width: 300)

            HStack(spacing: 16) {
                Text("已完成 \(service.completedCount) / \(service.totalCount)")
                    .font(.caption)
                if service.failedCount > 0 {
                    Text("失敗 \(service.failedCount)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Button("取消") {
                appVM.cancelBatch()
            }
            .buttonStyle(.bordered)
        }
        .padding(40)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(.regularMaterial)
                .shadow(radius: 20)
        }
    }
}

// MARK: - Results

private struct CanvasResultsPanel: View {
    @Environment(CanvasViewModel.self) private var appVM

    var body: some View {
        let service = appVM.batchService

        VStack(spacing: 16) {
            Image(systemName: service.failedCount > 0
                  ? "exclamationmark.circle.fill"
                  : "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(service.failedCount > 0 ? .orange : .green)

            Text("排版完成")
                .font(.title2)
                .fontWeight(.medium)

            HStack(spacing: 20) {
                StatBadge(value: "\(service.completedCount)", label: "成功", color: .green)

                if service.failedCount > 0 {
                    StatBadge(value: "\(service.failedCount)", label: "失敗", color: .red)
                }

                if service.cancelledCount > 0 {
                    StatBadge(
                        value: "\(service.cancelledCount)",
                        label: "已取消",
                        color: .secondary
                    )
                }
            }

            if service.heavilyUpscaledCount > 0 {
                Text("有 \(service.heavilyUpscaledCount) 張放大超過 2 倍，邊緣會變糊")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            let failed = service.failedTasks
            if !failed.isEmpty {
                Divider().frame(width: 300)

                VStack(alignment: .leading, spacing: 4) {
                    Text("失敗項目：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(failed) { task in
                                HStack {
                                    Text(task.item.fileName)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Text(task.errorMessage ?? L("未知錯誤"))
                                        .foregroundStyle(.red)
                                }
                                .font(.caption2)
                            }
                        }
                    }
                    .frame(maxHeight: 100)
                }
                .frame(width: 300)
            }

            Divider().frame(width: 300)

            HStack(spacing: 12) {
                if service.completedCount > 0 {
                    Button("在 Finder 中顯示") {
                        appVM.showOutputInFinder()
                    }
                    .buttonStyle(.bordered)
                }

                Button("關閉") {
                    appVM.dismissBatchResults()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(40)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(.regularMaterial)
                .shadow(radius: 20)
        }
    }
}

private struct StatBadge: View {
    let value: String
    let label: LocalizedStringKey
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
