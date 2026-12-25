import Foundation

// MARK: - Presentation

/// Translation layer for `ProcessingFailure`.
///
/// This is the only place where a processing failure becomes human-readable text.
/// Keeping it out of the services means the services carry no language, and their
/// tests can assert on cases instead of on strings.
extension ProcessingFailure {
    var userMessage: String {
        switch self {
        // Image
        case .cannotReadImage:            L("無法讀取圖片檔案")
        case .cannotDecodeImage:          L("無法解碼圖片")
        case .cannotCreateImageOutput:    L("無法建立輸出檔案")
        case .cannotWriteImage:           L("無法完成圖片寫入")
        case .unsupportedOutputFormat:    L("不支援的輸出格式")
        case .webpEncodingFailed(let detail):
            L("WebP 編碼失敗：\(detail)")
        case .tooLargeForWebP:            L("WebP 每邊最多 16383 px，請設定最大寬度或改用其他格式")
        case .noIconSizeFits:             L("圖片比勾選的 ICO 尺寸都小")
        case .watermarkImageUnreadable:   L("讀不到浮水印圖片，請在浮水印設定選擇圖片")

        // SVG
        case .svgNeedsOtherFiles:         L("SVG 引用了外部的圖片、字型或樣式，轉出來會不完整")
        case .svgIsBlank:                 L("SVG 沒有畫出任何內容")
        case .outputTooLarge:             L("輸出尺寸太大，請縮小 SVG 寬度")

        // Video
        case .cannotLoadVideo:            L("無法載入影片檔案")
        case .cannotCreateVideoOutput:    L("無法建立輸出檔案")
        case .cannotWriteVideo:           L("無法完成檔案寫入")
        case .noFramesExtracted:          L("無法從影片中擷取任何畫面")

        // Shared
        case .outputDirectoryNotWritable: L("輸出目錄沒有寫入權限")
        case .cloudFileNotDownloaded:     L("iCloud 檔案尚未下載，請先在 Finder 中下載此檔案")

        // Already localized by its originator
        case .underlying(let message):    message
        }
    }
}

// MARK: - Interop

/// Lets `ProcessingFailure` still print sensibly if it escapes into a generic
/// error path (logs, `localizedDescription` on an untyped `Error`).
extension ProcessingFailure: LocalizedError {
    var errorDescription: String? { userMessage }
}

extension ProcessingFailure {
    /// Wrap an arbitrary thrown error, preserving our own cases.
    static func wrapping(_ error: Error) -> ProcessingFailure {
        (error as? ProcessingFailure) ?? .underlying(error.localizedDescription)
    }
}
