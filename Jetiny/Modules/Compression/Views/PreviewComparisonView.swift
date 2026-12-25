import SwiftUI

struct PreviewComparisonView: View {
    let item: MediaItem
    @Environment(CompressionViewModel.self) private var appVM
    @State private var originalImage: NSImage?
    @State private var compressedImage: NSImage?
    /// What an ICO holds, instead of `compressedImage`.
    @State private var iconImages: [CGImage] = []
    @State private var compressedSize: Int64?
    /// Why there is nothing to show.
    @State private var failure: ProcessingFailure?
    @State private var isGenerating = false
    /// The file `compressedImage` belongs to.
    @State private var previewedItemID: UUID?
    /// Kept for the life of the view, so that measurements queue up on it.
    @State private var sizeService = ImageProcessingService()

    var body: some View {
        GroupBox("預覽對比") {
            VStack(spacing: 12) {
                if let failure {
                    Text(failure.userMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 100)
                } else if !iconImages.isEmpty {
                    IconPreview(images: iconImages)
                    if let compressedSize {
                        Text(compressedSize.formattedFileSize)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                } else if originalImage != nil || compressedImage != nil {
                    HStack(spacing: 16) {
                        // Original
                        VStack(spacing: 4) {
                            Text("原圖")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let originalImage {
                                Image(nsImage: originalImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxHeight: 250)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            Text(item.formattedSize)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)

                        // Compressed
                        VStack(spacing: 4) {
                            HStack(spacing: 4) {
                                Text("壓縮後")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if isGenerating {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                            }
                            if let compressedImage {
                                Image(nsImage: compressedImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxHeight: 250)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            } else {
                                Rectangle()
                                    .fill(Color.secondary.opacity(0.1))
                                    .frame(maxHeight: 250)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay {
                                        if isGenerating {
                                            ProgressView()
                                        } else {
                                            Text("調整設定後顯示")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                            }
                            // The line stays while the size is being worked out, so
                            // the two images keep level with each other.
                            Text(compressedSize?.formattedFileSize ?? " ")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // Savings summary
                    if let compressedSize, item.fileSize > 0 {
                        let saved = Double(item.fileSize - compressedSize) / Double(item.fileSize) * 100
                        HStack {
                            Text("\(item.formattedSize) → \(compressedSize.formattedFileSize)")
                            if item.isSVG {
                                // Drawing instructions against pixels: a percentage says nothing.
                            } else if saved > 0 {
                                Text("(壓縮 \(String(format: "%.0f", saved))%)")
                                    .foregroundStyle(.green)
                            } else {
                                Text("(增大 \(String(format: "%.0f", -saved))%)")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.caption)
                    } else if isGenerating && canMeasureSize {
                        // Holds the summary's place, so nothing below moves when it arrives.
                        Text(" ")
                            .font(.caption)
                    }
                } else {
                    ProgressView()
                        .frame(height: 200)
                }
            }
            .padding(4)
        }
        .task(id: item.id) {
            let thumbnail = await loadThumbnail()
            guard !Task.isCancelled else { return }
            originalImage = thumbnail
        }
        .task(id: request) {
            await refresh()
        }
    }

    private var canMeasureSize: Bool {
        ImageProcessor().canMeasureOutputSize(of: item, settings: appVM.settings)
    }

    /// Everything the right-hand side depends on. A change to any of it starts a
    /// new refresh and cancels the one under way.
    private struct Request: Equatable {
        let itemID: UUID
        let format: OutputImageFormat
        let quality: Double
        let maxWidth: Int?
        let stripEXIF: Bool
        let svgWidth: Int
        let iconSizes: Set<Int>
        let watermark: WatermarkSettings
    }

    private var request: Request {
        let settings = appVM.settings
        return Request(
            itemID: item.id,
            format: settings.outputImageFormat,
            quality: settings.quality,
            maxWidth: settings.maxWidth,
            stripEXIF: settings.stripEXIF,
            svgWidth: settings.svgWidth,
            iconSizes: settings.iconSizes,
            watermark: settings.watermark
        )
    }

    private func loadThumbnail() async -> NSImage? {
        let url = item.url
        return await Task.detached(priority: .medium) {
            await MediaThumbnail.load(from: url, maxPixelSize: 512).map { NSImage(cgImage: $0) }
        }.value
    }

    /// Two steps: a small copy to look at, which is quick, then the real size,
    /// which takes a conversion of the whole image.
    ///
    /// Nothing is stored after a cancellation. By then the view is showing another
    /// file or other settings, and a late result would be shown as theirs.
    private func refresh() async {
        // A size belongs to the settings it was measured with; while the new one
        // is on its way, no number is better than the old one.
        compressedSize = nil
        isGenerating = true

        if previewedItemID == item.id {
            // Settings are being changed: wait for the slider to come to rest.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        } else {
            previewedItemID = item.id
            compressedImage = nil
            iconImages = []
            failure = nil
        }

        let settings = appVM.settings
        let outcome = await renderPreview(settings: settings)
        guard !Task.isCancelled else { return }
        switch outcome {
        case .success(let preview):
            failure = nil
            compressedImage = preview.image
            iconImages = preview.iconImages
            // An ICO is made in full, so its size is already the real one.
            compressedSize = preview.iconImages.isEmpty ? nil : preview.fileSize
        case .failure(let reason):
            failure = reason
            compressedImage = nil
            iconImages = []
        }

        if canMeasureSize, compressedImage != nil {
            let size = try? await measureSize(settings: settings)
            guard !Task.isCancelled else { return }
            compressedSize = size
        }
        isGenerating = false
    }

    private func measureSize(settings: CompressionSettings) async throws -> Int64 {
        let drawings = try await ImageProcessor.drawings(for: item.url, settings: settings)
        return try await sizeService.measureOutputSize(
            sourceURL: item.url, drawings: drawings, settings: settings
        )
    }

    private struct Preview {
        var image: NSImage?
        var iconImages: [CGImage] = []
        let fileSize: Int64
    }

    private func renderPreview(settings: CompressionSettings) async -> Result<Preview, ProcessingFailure> {
        let url = item.url
        return await Task.detached(priority: .medium) {
            var previewSettings = settings
            previewSettings.outputDirectoryURL = FileService.tempDirectory
            // Cap preview resolution to 800px to save memory and CPU
            previewSettings.maxWidth = min(settings.maxWidth ?? 800, 800)

            do {
                let result = try await ImageProcessingService().processImage(
                    sourceURL: url,
                    drawings: ImageProcessor.drawings(for: url, settings: previewSettings),
                    settings: previewSettings,
                    progressHandler: { _ in }
                )
                // Clean up temp file immediately
                defer { try? FileManager.default.removeItem(at: result.outputURL) }

                if settings.outputImageFormat == .ico {
                    return .success(Preview(
                        iconImages: try IconEncoder.read(result.outputURL), fileSize: result.compressedSize
                    ))
                }
                return .success(Preview(
                    image: NSImage(contentsOf: result.outputURL), fileSize: result.compressedSize
                ))
            } catch {
                return .failure(.wrapping(error))
            }
        }.value
    }
}
