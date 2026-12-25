import SwiftUI

struct TypefaceOverlayView: View {
    @Environment(TypefaceViewModel.self) private var fontVM

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()

            Group {
                if fontVM.batchService.isProcessing {
                    TypefaceProgressPanel()
                } else {
                    TypefaceResultsPanel()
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
}

// MARK: - Progress

private struct TypefaceProgressPanel: View {
    @Environment(TypefaceViewModel.self) private var fontVM

    var body: some View {
        let service = fontVM.batchService

        VStack(spacing: 20) {
            Text("轉檔中...")
                .font(.title2)
                .fontWeight(.medium)

            if let current = service.tasks.first(where: { $0.status == .working }) {
                Text(verbatim: "\(current.item.fileName) → \(current.format.name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 300)
            }

            ProgressView(value: service.overallProgress)
                .progressViewStyle(.linear)
                .frame(width: 300)

            HStack(spacing: 16) {
                Text("已完成 \(service.completedCount) / \(service.totalCount)")
                if service.failedCount > 0 {
                    Text("失敗 \(service.failedCount)")
                        .foregroundStyle(.red)
                }
            }
            .font(.caption)

            Button(service.isCancelling ? "正在取消..." : "取消") { fontVM.cancelBatch() }
                .buttonStyle(.bordered)
                .disabled(service.isCancelling)
        }
    }
}

// MARK: - Results

private struct TypefaceResultsPanel: View {
    @Environment(TypefaceViewModel.self) private var fontVM

    var body: some View {
        let service = fontVM.batchService
        let failed = service.failedTasks
        let stoppedBeforeAnything = service.cancelledCount > 0 && service.completedCount == 0 && failed.isEmpty

        VStack(spacing: 16) {
            Group {
                if stoppedBeforeAnything {
                    Image(systemName: "slash.circle.fill").foregroundStyle(.secondary)
                } else if failed.isEmpty {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                }
            }
            .font(.system(size: 48))

            Text(stoppedBeforeAnything ? "已取消" : "轉檔完成")
                .font(.title2)
                .fontWeight(.medium)

            HStack(spacing: 16) {
                if service.completedCount > 0 {
                    Label("\(service.completedCount) 成功", systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                }
                if !failed.isEmpty {
                    Label("\(failed.count) 失敗", systemImage: "xmark.circle")
                        .foregroundStyle(.red)
                }
                if service.alreadyInFormatCount > 0 {
                    Label("\(service.alreadyInFormatCount) 個本來就是這個格式", systemImage: "minus.circle")
                        .foregroundStyle(.secondary)
                }
                if service.cancelledCount > 0 {
                    Label("\(service.cancelledCount) 已取消", systemImage: "slash.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)

            // Failures first: they are what needs attention.
            let listed = failed + service.tasks.filter { $0.result != nil }
            if !listed.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(listed) { TypefaceResultRow(task: $0) }
                    }
                }
                .frame(height: min(CGFloat(listed.count) * 20, 160))
            }

            Divider()

            HStack(spacing: 12) {
                if service.completedCount > 0 {
                    Button("在 Finder 中顯示") { fontVM.showOutputInFinder() }
                        .buttonStyle(.bordered)
                }
                Button("關閉") { fontVM.dismissBatchResults() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 400)
    }
}

private struct TypefaceResultRow: View {
    let task: TypefaceTask

    var body: some View {
        HStack(spacing: 8) {
            if let result = task.result {
                Text(result.outputURL.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(verbatim: "\(task.item.fileSize.formattedFileSize) → \(result.byteSize.formattedFileSize)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else if let failure = task.failure {
                Text(verbatim: "\(task.item.fileName) → \(task.format.name)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(failure.userMessage)
                    .lineLimit(1)
                    .foregroundStyle(.red)
                    .help(failure.userMessage)
                    .layoutPriority(1)
            }
        }
        .font(.caption)
    }
}
