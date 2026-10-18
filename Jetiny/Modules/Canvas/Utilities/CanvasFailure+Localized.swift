import Foundation

// MARK: - Presentation

/// Translation layer for `CanvasFailure`.
///
/// The one place a placement failure becomes human-readable text. It arrives now
/// rather than with the type itself because the wording had nowhere to be shown
/// until there were views — and untranslated keys sitting in the shared catalog
/// with no screen behind them is how an English build ends up showing Chinese.
extension CanvasFailure {
    var userMessage: String {
        switch self {
        case .cannotReadImage:            L("無法讀取圖片檔案")
        case .noArtworkFound:             L("整張圖都是背景，找不到可以擺放的內容")
        case .cannotCreateContext:        L("無法建立輸出畫布")
        case .cannotEncodeImage:          L("無法編碼 PNG")
        case .cannotWriteFile:            L("無法完成檔案寫入")
        case .outputDirectoryNotWritable: L("輸出目錄沒有寫入權限")

        // Already localized by its originator
        case .underlying(let message):    message
        }
    }
}

// MARK: - Interop

/// Lets `CanvasFailure` still print sensibly if it escapes into a generic error
/// path (logs, `localizedDescription` on an untyped `Error`).
extension CanvasFailure: LocalizedError {
    var errorDescription: String? { userMessage }
}
