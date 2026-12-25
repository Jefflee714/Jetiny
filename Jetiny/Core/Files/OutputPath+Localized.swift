import Foundation

/// Translation layer for `OutputPath.Failure`.
///
/// Modules pass on an error they do not know by its `localizedDescription`, so
/// supplying one here is enough for every module to show it in the app's language.
extension OutputPath.Failure: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .noFreeName: L("輸出資料夾裡同名的檔案太多，找不到可用的檔名")
        }
    }
}
