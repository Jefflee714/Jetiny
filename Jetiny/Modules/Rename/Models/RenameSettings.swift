import SwiftUI

// MARK: - Rename Mode

enum RenameMode: String, CaseIterable, Identifiable, Sendable, Equatable {
    case format
    case replaceText
    case addText
    case position

    var id: String { rawValue }

    var localizedName: LocalizedStringKey {
        switch self {
        case .format: "格式化"
        case .replaceText: "取代文字"
        case .addText: "加入文字"
        case .position: "指定位置"
        }
    }
}

// MARK: - Format Settings (custom text + sequential number)

struct FormatSettings: Sendable, Equatable {
    var customText: String = ""
    var separator: String = "_"     // "_", "-", " ", ""
    var startNumber: Int = 1
    var digitCount: Int = 2         // 2=01, 3=001, 4=0001
}

// MARK: - Replace Text Settings (find → replace)

struct ReplaceTextSettings: Sendable, Equatable {
    var findText: String = ""
    var replaceText: String = ""
    var caseSensitive: Bool = false
}

// MARK: - Add Text Settings (prefix / suffix)

struct AddTextSettings: Sendable, Equatable {
    var prefix: String = ""
    var suffix: String = ""
}

// MARK: - Position Settings (insert or remove beside the Nth character)

struct PositionSettings: Sendable, Equatable {
    enum Origin: Sendable {
        case start, end
    }

    /// In reading order, whichever end is counted from.
    enum Side: Sendable {
        case before, after
    }

    enum Action: Sendable {
        case insert, remove, removeAll
    }

    /// No name can be longer than this, so there is nothing to count to beyond it.
    static let countRange = 1...RenameService.maxFileNameBytes

    var origin: Origin = .start
    var position: Int = 1
    var side: Side = .after
    var action: Action = .insert
    var insertText: String = ""
    var removeCount: Int = 1

    /// Removing text easily leaves several files with the same name; a number at
    /// the end keeps them apart.
    var addsNumber: Bool = false
    var separator: String = "_"
    var startNumber: Int = 1
    var digitCount: Int = 2
}

// MARK: - Combined Settings

struct RenameSettings: Sendable, Equatable {
    var mode: RenameMode = .format
    var formatSettings = FormatSettings()
    var replaceSettings = ReplaceTextSettings()
    var addTextSettings = AddTextSettings()
    var positionSettings = PositionSettings()
}
