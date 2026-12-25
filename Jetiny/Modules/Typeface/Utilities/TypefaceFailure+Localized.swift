import Foundation

/// The only place where a font failure becomes text for people.
extension TypefaceFailure {
    var userMessage: String {
        switch self {
        case .notAFont:           L("不是字體檔")
        case .damaged:            L("字體檔損壞或不完整")
        case .collection:         L("一個檔裡有多個字體（TTC），目前不支援")
        case .systemNeedsUpdate:  L("這個 macOS 版本讀 WOFF2 不安全，請先更新系統")
        case .tooLarge:           L("字體檔太大（上限 256 MB）")
        case .cannotEncode:       L("無法壓縮字體")
        case .verificationFailed: L("轉出的字體跟原檔不一致，沒有存檔")
        case .cancelled:          L("已取消")
        // Already localized by the system.
        case .underlying(let message): message
        }
    }
}
