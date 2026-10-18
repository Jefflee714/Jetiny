import Foundation

// MARK: - Preview Result

struct RenamePreview: Identifiable, Equatable {
    var id: UUID { item.id }
    let item: RenameItem
    let newName: String
    let hasConflict: Bool       // 批次內多個檔案產生相同名稱
    let existsOnDisk: Bool      // 目標檔名在磁碟上已存在
    let isSkipped: Bool
    let isEmpty: Bool
    let isUnchanged: Bool
    let hasIllegalChars: Bool
    let isTooLong: Bool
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
    /// Accepts every file type, deliberately — see docs/known-issues.md.
    ///
    /// The walk itself lives in `FileDiscovery`; accepting everything is the
    /// only part specific to this module, and it is the closure below.
    static func discoverFiles(at urls: [URL]) -> [RenameItem] {
        FileDiscovery.discover(at: urls) { RenameItem(url: $0) }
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
        var rawPreviews: [(item: RenameItem, newStem: String, skipped: Bool)] = []

        for (index, item) in items.enumerated() {
            switch settings.mode {
            case .format:
                let stem = formatName(index: index, settings: settings.formatSettings)
                rawPreviews.append((item, stem, false))

            case .replaceText:
                let result = replaceName(item: item, settings: settings.replaceSettings)
                rawPreviews.append((item, result.stem, result.skipped))

            case .addText:
                let stem = addTextName(item: item, settings: settings.addTextSettings)
                rawPreviews.append((item, stem, false))
            }
        }

        // Step 2: Build full filenames and detect issues
        var fullNames: [(item: RenameItem, newName: String, skipped: Bool, isEmpty: Bool, isUnchanged: Bool, hasIllegalChars: Bool, isTooLong: Bool)] = []

        for entry in rawPreviews {
            let trimmedStem = entry.newStem.trimmingCharacters(in: .whitespaces)
            let ext = entry.item.fileExtension
            let newName: String
            if ext.isEmpty {
                newName = trimmedStem
            } else {
                newName = trimmedStem.isEmpty ? "" : "\(trimmedStem).\(ext)"
            }

            let isEmpty = trimmedStem.isEmpty && !entry.skipped
            let isUnchanged = newName == entry.item.fileName

            // Validate filename
            let hasIllegal = !entry.skipped && !isEmpty && !isUnchanged && containsIllegalChars(newName)
            let tooLong = !entry.skipped && !isEmpty && !isUnchanged && isFileNameTooLong(newName)

            fullNames.append((entry.item, newName, entry.skipped, isEmpty, isUnchanged, hasIllegal, tooLong))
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
        var movingSourceURLs: Set<URL> = []
        for (entry, hasConflict) in zip(fullNames, conflicts)
        where !entry.skipped && !entry.isEmpty && !entry.isUnchanged
            && !entry.hasIllegalChars && !entry.isTooLong && !hasConflict {
            movingSourceURLs.insert(entry.item.url)
        }

        return zip(fullNames, conflicts).map { (entry, hasConflict) in
            // Check if target file already exists on disk AND is not a source that is
            // moving away AND is not the source itself under a different case
            let existsOnDisk: Bool
            if !entry.skipped && !entry.isEmpty && !entry.isUnchanged && !hasConflict {
                let targetURL = entry.item.directoryURL.appendingPathComponent(entry.newName)
                existsOnDisk = fm.fileExists(atPath: targetURL.path)
                    && !movingSourceURLs.contains(targetURL)
                    && !isCaseOnlySelfRename(source: entry.item.url, target: targetURL)
            } else {
                existsOnDisk = false
            }

            return RenamePreview(
                item: entry.item,
                newName: entry.newName,
                hasConflict: hasConflict,
                existsOnDisk: existsOnDisk,
                isSkipped: entry.skipped,
                isEmpty: entry.isEmpty,
                isUnchanged: entry.isUnchanged,
                hasIllegalChars: entry.hasIllegalChars,
                isTooLong: entry.isTooLong
            )
        }
    }

    // MARK: - Name Computation Helpers

    private static func formatName(index: Int, settings: FormatSettings) -> String {
        let number = settings.startNumber + index
        let padded = String(format: "%0\(settings.digitCount)d", number)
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

    /// Execute file renames sequentially. Returns results for each preview.
    static func executeRenames(previews: [RenamePreview]) -> [RenameResult] {
        let fm = FileManager.default
        var results: [RenameResult] = []

        for preview in previews {
            // Skip items that shouldn't be renamed
            if preview.isSkipped {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .skipped(reason: .searchTextNotFound)
                ))
                continue
            }

            if preview.isEmpty {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .skipped(reason: .emptyName)
                ))
                continue
            }

            if preview.hasConflict {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .skipped(reason: .nameConflictInBatch)
                ))
                continue
            }

            if preview.existsOnDisk {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .failed(reason: .targetExistsOnDisk)
                ))
                continue
            }

            if preview.isUnchanged {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .skipped(reason: .nameUnchanged)
                ))
                continue
            }

            if preview.hasIllegalChars {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .failed(reason: .illegalCharacters)
                ))
                continue
            }

            if preview.isTooLong {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .failed(reason: .nameTooLong)
                ))
                continue
            }

            // Execute rename
            let newURL = preview.item.directoryURL.appendingPathComponent(preview.newName)

            // Check if destination already exists on disk. A case-only rename of a
            // file onto itself is not an existing destination — see
            // `isCaseOnlySelfRename`. This must stay in step with the identical
            // exemption in `generatePreviews`, or the preview passes and this fails.
            if fm.fileExists(atPath: newURL.path),
               !isCaseOnlySelfRename(source: preview.item.url, target: newURL) {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .failed(reason: .targetFileExists)
                ))
                continue
            }

            do {
                try fm.moveItem(at: preview.item.url, to: newURL)
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: newURL,
                    status: .success
                ))
            } catch {
                results.append(RenameResult(
                    originalURL: preview.item.url,
                    newURL: nil,
                    status: .failed(reason: .underlying(error.localizedDescription))
                ))
            }
        }

        return results
    }

    // MARK: - Undo

    /// Reverse a batch of renames. Returns the number of successfully reverted files.
    static func undoRenames(record: RenameUndoRecord) -> (reverted: Int, failed: Int) {
        let fm = FileManager.default
        var reverted = 0
        var failed = 0

        // Reverse in opposite order to handle any potential dependencies
        for entry in record.entries.reversed() {
            do {
                try fm.moveItem(at: entry.newURL, to: entry.originalURL)
                reverted += 1
            } catch {
                failed += 1
            }
        }

        return (reverted, failed)
    }
}
