import Foundation

// MARK: - Presentation

/// Translation layer for rename outcomes.
///
/// The only place where a skip reason or rename failure becomes human-readable text.
extension RenameSkipReason {
    var userMessage: String {
        switch self {
        case .searchTextNotFound:  L("搜尋文字不存在")
        case .emptyName:           L("新名稱為空")
        case .nameConflictInBatch: L("批次內名稱衝突")
        case .nameUnchanged:       L("名稱未改變")
        }
    }
}

extension RenameFailure {
    var userMessage: String {
        switch self {
        case .targetExistsOnDisk: L("目標檔名在磁碟上已存在")
        case .targetFileExists:   L("目標檔案已存在")
        case .illegalCharacters:  L("檔名含有非法字元（/ 或 :）")
        case .nameTooLong:        L("檔名超過 255 bytes 上限")

        // Already localized by Foundation
        case .underlying(let message): message
        }
    }
}
