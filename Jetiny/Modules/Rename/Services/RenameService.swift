import Foundation

// MARK: - Preview Result

struct RenamePreview: Identifiable, Equatable {
    var id: UUID { item.id }
    let item: RenameItem
    let newName: String
    let hasConflict: Bool       // 批次內多個檔案產生相同名稱
    let existsOnDisk: Bool      // 目標檔名在磁碟上已存在
    let skipReason: RenameSkipReason?
    let isEmpty: Bool
    let isUnchanged: Bool
    let hasIllegalChars: Bool
    let isTooLong: Bool
    let startsWithDot: Bool     // 改完會變成隱藏檔

    /// Both names in pieces, for showing what changes. Empty in the modes that do
    /// not work by position.
    let originalParts: [RenameNamePart]
    let newParts: [RenameNamePart]

    var isSkipped: Bool { skipReason != nil }
}

// MARK: - Undo Record

struct RenameUndoRecord: Sendable {
    let entries: [(newURL: URL, originalURL: URL)]
    let timestamp: Date
}

// MARK: - Execution Result

struct RenameResult: Identifiable {
    let id = UUID()
    let originalURL: URL
    /// Where the file is now, when that is no longer `originalURL`.
    let newURL: URL?
    let status: RenameResultStatus
}

enum RenameResultStatus {
    case success
    case skipped(reason: RenameSkipReason)
    case failed(reason: RenameFailure)
}

// MARK: - Rename Service

enum RenameService {

    // MARK: - File Discovery (ALL file types)

    /// Discover all regular files from URLs (files or directories).
    /// Accepts every file type, deliberately.
    ///
    /// The walk itself lives in `FileDiscovery`; accepting everything is the
    /// only part specific to this module, and it is the closure below.
    ///
    /// The result is sorted the way Finder sorts names, folder by folder. Neither
    /// a folder's contents nor dropped files arrive in any particular order, and
    /// here the order decides which file gets which number.
    static func discoverFiles(at urls: [URL]) -> [RenameItem] {
        FileDiscovery.discover(at: urls) { RenameItem(url: $0) }.sorted { a, b in
            let folders = a.directoryURL.path.localizedStandardCompare(b.directoryURL.path)
            return folders == .orderedSame
                ? a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
                : folders == .orderedAscending
        }
    }

    // MARK: - Filename Validation

    /// Characters that are illegal in macOS filenames
    private static let illegalCharacters: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "/:")      // macOS filesystem illegal
        set.insert(Unicode.Scalar(0))       // null byte
        return set
    }()

    /// APFS filename byte limit (UTF-8)
    static let maxFileNameBytes = 255

    /// Check if a filename contains illegal characters
    static func containsIllegalChars(_ name: String) -> Bool {
        name.unicodeScalars.contains { illegalCharacters.contains($0) }
    }

    /// Check if a filename exceeds the byte limit
    static func isFileNameTooLong(_ name: String) -> Bool {
        name.utf8.count > maxFileNameBytes
    }

    // MARK: - Case-Only Self Rename

    /// True when `target` names the very same file as `source`, differing only in
    /// the case of the path.
    ///
    /// APFS is case-insensitive by default, so `fileExists` says "yes" for the
    /// target of `img.jpg` → `IMG.jpg` — but the file it found *is* the source.
    /// Reading that as a collision blocks a legitimate rename.
    ///
    /// The identity is confirmed by inode + device rather than by the paths alone,
    /// so on a genuinely case-sensitive volume — where `img.jpg` and `IMG.jpg` are
    /// two different files — this returns false and the collision still stands.
    /// The check is deliberately narrower than the source-URL exemption above: it
    /// clears one file against itself, nothing else.
    static func isCaseOnlySelfRename(source: URL, target: URL) -> Bool {
        guard source.path != target.path,
              source.path.lowercased() == target.path.lowercased() else { return false }

        let fm = FileManager.default
        guard let sourceAttrs = try? fm.attributesOfItem(atPath: source.path),
              let targetAttrs = try? fm.attributesOfItem(atPath: target.path),
              let sourceInode = sourceAttrs[.systemFileNumber] as? NSNumber,
              let targetInode = targetAttrs[.systemFileNumber] as? NSNumber,
              let sourceDevice = sourceAttrs[.systemNumber] as? NSNumber,
              let targetDevice = targetAttrs[.systemNumber] as? NSNumber
        else { return false }

        return sourceInode == targetInode && sourceDevice == targetDevice
    }

    // MARK: - Preview Generation

    /// Generate preview results for all items. Safe to call from any thread, and
    /// callers do call it off the main actor — but it is not pure: `existsOnDisk`
    /// stats the disk, so the same inputs can give different answers over time.
    static func generatePreviews(items: [RenameItem], settings: RenameSettings) -> [RenamePreview] {
        // Step 1: Compute new names
        var rawPreviews: [(item: RenameItem, newStem: String, skipReason: RenameSkipReason?, parts: [RenameNamePart])] = []
        var numberedCount = 0

        for (index, item) in items.enumerated() {
            switch settings.mode {
            case .format:
                let stem = formatName(index: index, settings: settings.formatSettings)
                rawPreviews.append((item, stem, nil, []))

            case .replaceText:
                let result = replaceName(item: item, settings: settings.replaceSettings)
                rawPreviews.append((item, result.stem, result.skipped ? .searchTextNotFound : nil, []))

            case .addText:
                let stem = addTextName(item: item, settings: settings.addTextSettings)
                rawPreviews.append((item, stem, nil, []))

            case .position:
                let position = settings.positionSettings
                guard var parts = PositionEdit.parts(of: item.nameWithoutExtension, settings: position) else {
                    rawPreviews.append((item, item.nameWithoutExtension, .nameTooShort, []))
                    continue
                }
                if position.addsNumber {
                    let number = sequenceNumber(
                        index: numberedCount, start: position.startNumber, digits: position.digitCount
                    )
                    parts.append(RenameNamePart(text: position.separator + number, kind: .inserted))
                    numberedCount += 1
                }
                let stem = parts.filter { $0.kind != .removed }.map(\.text).joined()
                rawPreviews.append((item, stem, nil, parts))
            }
        }

        // Step 2: Build full filenames and detect issues
        var fullNames: [(item: RenameItem, newName: String, skipReason: RenameSkipReason?, skipped: Bool, isEmpty: Bool, isUnchanged: Bool, hasIllegalChars: Bool, isTooLong: Bool, startsWithDot: Bool, parts: [RenameNamePart])] = []

        for entry in rawPreviews {
            let trimmedStem = entry.newStem.trimmingCharacters(in: .whitespaces)
            let ext = entry.item.fileExtension
            let newName: String
            if ext.isEmpty {
                newName = trimmedStem
            } else {
                newName = trimmedStem.isEmpty ? "" : "\(trimmedStem).\(ext)"
            }

            let skipped = entry.skipReason != nil
            let isEmpty = trimmedStem.isEmpty && !skipped
            let isUnchanged = newName == entry.item.fileName

            // Validate filename
            let hasIllegal = !skipped && !isEmpty && !isUnchanged && containsIllegalChars(newName)
            let tooLong = !skipped && !isEmpty && !isUnchanged && isFileNameTooLong(newName)
            // Cutting a name in the middle easily leaves a dot in front; "v1.2" is enough.
            let turnsHidden = settings.mode == .position && !skipped && !isEmpty
                && newName.hasPrefix(".") && !entry.item.fileName.hasPrefix(".")

            fullNames.append((entry.item, newName, entry.skipReason, skipped, isEmpty, isUnchanged, hasIllegal, tooLong, turnsHidden, entry.parts))
        }

        // Step 3: Detect conflicts (same directory + same new name, case-insensitive)
        var nameGroups: [String: Int] = [:]
        for entry in fullNames where !entry.skipped && !entry.isEmpty && !entry.isUnchanged {
            let key = "\(entry.item.directoryURL.path)/\(entry.newName.lowercased())"
            nameGroups[key, default: 0] += 1
        }

        // Step 4: Build final previews (includes disk existence check)
        let fm = FileManager.default

        // Conflicts have to be known before the disk check below, because a blocked
        // item keeps its current name and so cannot free that name up for anyone.
        let conflicts = fullNames.map { entry in
            let key = "\(entry.item.directoryURL.path)/\(entry.newName.lowercased())"
            return !entry.skipped && !entry.isEmpty && !entry.isUnchanged
                && (nameGroups[key] ?? 0) > 1
        }

        // Sources whose current name really is about to become free. Aiming at one
        // of those is fine; aiming at a source that stays put — unchanged, skipped,
        // or blocked for any reason — is a genuine collision and must be reported.
        // Exempting every source URL regardless was a preview that went green and
        // then failed on execution, which is the one thing the preview exists to
        // prevent.
        //
        // Compared the way the volume compares names, or `IMG_01` would look taken
        // by an `img_01` that is on its way out.
        var names = RenameNameKeys()
        var movingSources: Set<String> = []
        for (entry, hasConflict) in zip(fullNames, conflicts)
        where !entry.skipped && !entry.isEmpty && !entry.isUnchanged
            && !entry.hasIllegalChars && !entry.isTooLong && !entry.startsWithDot && !hasConflict {
            movingSources.insert(names.key(for: entry.item.url))
        }

        return zip(fullNames, conflicts).map { (entry, hasConflict) in
            // Check if target file already exists on disk AND is not a source that is
            // moving away AND is not the source itself under a different case
            let existsOnDisk: Bool
            if !entry.skipped && !entry.isEmpty && !entry.isUnchanged && !hasConflict {
                let targetURL = entry.item.directoryURL.appendingPathComponent(entry.newName)
                existsOnDisk = fm.fileExists(atPath: targetURL.path)
                    && !movingSources.contains(names.key(for: targetURL))
                    && !isCaseOnlySelfRename(source: entry.item.url, target: targetURL)
            } else {
                existsOnDisk = false
            }

            return RenamePreview(
                item: entry.item,
                newName: entry.newName,
                hasConflict: hasConflict,
                existsOnDisk: existsOnDisk,
                skipReason: entry.skipReason,
                isEmpty: entry.isEmpty,
                isUnchanged: entry.isUnchanged,
                hasIllegalChars: entry.hasIllegalChars,
                isTooLong: entry.isTooLong,
                startsWithDot: entry.startsWithDot,
                originalParts: entry.parts.isEmpty ? [] : entry.parts.filter { $0.kind != .inserted }
                    + keptEnding(String(entry.item.fileName.dropFirst(entry.item.nameWithoutExtension.count))),
                newParts: entry.parts.isEmpty ? [] : entry.parts.filter { $0.kind != .removed }.trimmingWhitespace()
                    + keptEnding(entry.item.fileExtension.isEmpty ? "" : ".\(entry.item.fileExtension)")
            )
        }
    }

    // MARK: - Name Computation Helpers

    private static func keptEnding(_ text: String) -> [RenameNamePart] {
        text.isEmpty ? [] : [RenameNamePart(text: text, kind: .kept)]
    }

    private static func sequenceNumber(index: Int, start: Int, digits: Int) -> String {
        // `%ld`, not `%d`: the latter cuts anything above 2,147,483,647 short, and a
        // start number written as a date and time is above that. Wrapping instead of
        // trapping at the very top keeps a mistyped number from ending the app.
        String(format: "%0\(digits)ld", start &+ index)
    }

    private static func formatName(index: Int, settings: FormatSettings) -> String {
        let padded = sequenceNumber(index: index, start: settings.startNumber, digits: settings.digitCount)
        if settings.customText.isEmpty {
            return padded
        }
        return settings.customText + settings.separator + padded
    }

    private static func replaceName(
        item: RenameItem,
        settings: ReplaceTextSettings
    ) -> (stem: String, skipped: Bool) {
        let stem = item.nameWithoutExtension

        // Empty find text → nothing to do
        guard !settings.findText.isEmpty else {
            return (stem, true)
        }

        let options: String.CompareOptions = settings.caseSensitive ? [] : [.caseInsensitive]
        if stem.range(of: settings.findText, options: options) != nil {
            let replaced = stem.replacingOccurrences(
                of: settings.findText,
                with: settings.replaceText,
                options: options
            )
            return (replaced, false)
        }

        return (stem, true) // not found → skip
    }

    private static func addTextName(item: RenameItem, settings: AddTextSettings) -> String {
        settings.prefix + item.nameWithoutExtension + settings.suffix
    }

    // MARK: - Execution

    /// Rename the files. Results are in the order of `previews`, whatever order the
    /// files had to be handled in.
    static func executeRenames(previews: [RenamePreview]) -> [RenameResult] {
        let refusals = previews.map(refusal)
        let ready = previews.indices.filter { refusals[$0] == nil }
        let moves = ready.map { index in
            let item = previews[index].item
            return RenameMover.Move(
                source: item.url,
                target: item.directoryURL.appendingPathComponent(previews[index].newName)
            )
        }

        var results = zip(previews, refusals).map { preview, refusal in
            RenameResult(
                originalURL: preview.item.url,
                newURL: nil,
                status: refusal ?? .skipped(reason: .nameUnchanged)     // Replaced below.
            )
        }
        for ((index, move), outcome) in zip(zip(ready, moves), RenameMover.run(moves)) {
            switch outcome {
            case .moved:
                results[index] = RenameResult(originalURL: move.source, newURL: move.target, status: .success)
            case .failed(let reason):
                results[index] = RenameResult(originalURL: move.source, newURL: nil, status: .failed(reason: reason))
            case .stranded(let url):
                results[index] = RenameResult(
                    originalURL: move.source,
                    newURL: url,
                    status: .failed(reason: .leftUnderTemporaryName(url.lastPathComponent))
                )
            }
        }
        return results
    }

    /// Why a file is not to be touched, or `nil` when it should be renamed.
    private static func refusal(_ preview: RenamePreview) -> RenameResultStatus? {
        if let reason = preview.skipReason { return .skipped(reason: reason) }
        if preview.isEmpty { return .skipped(reason: .emptyName) }
        if preview.hasConflict { return .skipped(reason: .nameConflictInBatch) }
        if preview.existsOnDisk { return .failed(reason: .targetExistsOnDisk) }
        if preview.isUnchanged { return .skipped(reason: .nameUnchanged) }
        if preview.hasIllegalChars { return .failed(reason: .illegalCharacters) }
        if preview.isTooLong { return .failed(reason: .nameTooLong) }
        if preview.startsWithDot { return .failed(reason: .startsWithDot) }
        return nil
    }

    // MARK: - Undo

    /// Reverse a batch of renames. For every entry, in order: where the file is now
    /// and whether that is its original name.
    ///
    /// Undoing meets the same names-in-use problem as renaming, so it goes through
    /// the same place.
    static func undoRenames(record: RenameUndoRecord) -> [(currentURL: URL, reverted: Bool)] {
        let moves = record.entries.map { RenameMover.Move(source: $0.newURL, target: $0.originalURL) }
        return zip(moves, RenameMover.run(moves)).map { move, outcome in
            switch outcome {
            case .moved:             (move.target, true)
            case .failed:            (move.source, false)
            case .stranded(let url): (url, false)
            }
        }
    }
}
