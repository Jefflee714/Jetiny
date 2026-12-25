import Foundation

/// A stretch of a file name and what a rename does with it, so that the preview
/// can show the difference and not just the result.
struct RenameNamePart: Equatable, Sendable {
    enum Kind: Sendable {
        case kept, removed, inserted
    }

    let text: String
    let kind: Kind
}

/// Inserting or removing text beside the Nth character of a name.
enum PositionEdit {

    /// The name in pieces: `kept` and `removed` together are the old name, `kept`
    /// and `inserted` together the new one. `nil` when the name has no Nth
    /// character.
    ///
    /// A character is what the reader sees as one, so a Chinese character counts as
    /// one and so does an emoji made of several code points.
    static func parts(of stem: String, settings: PositionSettings) -> [RenameNamePart]? {
        let characters = Array(stem)
        guard settings.position >= 1, settings.position <= characters.count else { return nil }

        let anchor = settings.origin == .start
            ? settings.position - 1
            : characters.count - settings.position
        let available = settings.side == .before ? anchor : characters.count - anchor - 1

        let removedCount: Int
        switch settings.action {
        case .insert:    removedCount = 0
        case .remove:    removedCount = min(max(settings.removeCount, 0), available)
        case .removeAll: removedCount = available
        }

        // The counted character itself is never inside this range.
        let removed = settings.side == .before
            ? (anchor - removedCount)..<anchor
            : (anchor + 1)..<(anchor + 1 + removedCount)

        return [
            RenameNamePart(text: String(characters[..<removed.lowerBound]), kind: .kept),
            RenameNamePart(text: String(characters[removed]), kind: .removed),
            RenameNamePart(text: settings.action == .insert ? settings.insertText : "", kind: .inserted),
            RenameNamePart(text: String(characters[removed.upperBound...]), kind: .kept),
        ].filter { !$0.text.isEmpty }
    }
}

extension [RenameNamePart] {
    /// The same trimming the finished name gets, applied to its pieces.
    func trimmingWhitespace() -> [RenameNamePart] {
        func isBlank(_ character: Character) -> Bool {
            character.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains)
        }
        var parts = self
        while let first = parts.first {
            let text = String(first.text.drop(while: isBlank))
            parts[0] = RenameNamePart(text: text, kind: first.kind)
            if !text.isEmpty { break }
            parts.removeFirst()
        }
        while let last = parts.last {
            var text = last.text
            while let character = text.last, isBlank(character) { text.removeLast() }
            parts[parts.count - 1] = RenameNamePart(text: text, kind: last.kind)
            if !text.isEmpty { break }
            parts.removeLast()
        }
        return parts
    }
}
