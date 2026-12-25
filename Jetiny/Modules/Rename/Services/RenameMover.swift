import Foundation

/// Carries out a batch of renames in which one file's new name may be another
/// file's current name.
///
/// Going down the list in order fails there: with `IMG_01`…`IMG_10` renumbered in
/// another order, every name a file is headed for is still in use when its turn
/// comes. So each file waits until the name it wants has been vacated, and files
/// that wait for each other in a circle are resolved by letting one of them step
/// aside under a temporary name.
///
/// Nothing here ever overwrites: a move whose target turns out to be taken is
/// reported as a failure and the file keeps its name. Where the volume can do it,
/// that holds even against something else taking the name at the same instant.
enum RenameMover {

    struct Move: Sendable {
        let source: URL
        let target: URL
    }

    enum Outcome: Equatable, Sendable {
        case moved
        /// The file still has the name it started with.
        case failed(RenameFailure)
        /// The file stepped aside, and then neither its new nor its old name could
        /// be given to it. It is intact, under this name.
        case stranded(at: URL)
    }

    /// Run the batch. Outcomes are in the order of `moves`.
    ///
    /// `perform` does a single rename; it is a parameter so that a failure at any
    /// point of a trade can be tried out.
    static func run(
        _ moves: [Move],
        perform: (URL, URL) throws -> Void = RenameMover.rename
    ) -> [Outcome] {
        var names = RenameNameKeys()
        var holder: [String: Int] = [:]
        for (index, move) in moves.enumerated() {
            holder[names.key(for: move.source)] = index
        }
        // For each file, the one that has to give up its name first.
        let waitsFor: [Int?] = moves.indices.map { index in
            let other = holder[names.key(for: moves[index].target)]
            return other == index ? nil : other
        }

        var outcomes = [Outcome?](repeating: nil, count: moves.count)

        for start in moves.indices {
            // Follow the names until one is free, already dealt with, or the line
            // comes back round to a file that is in it.
            var line: [Int] = []
            var place: [Int: Int] = [:]
            var next: Int? = start
            while let index = next, outcomes[index] == nil, place[index] == nil {
                place[index] = line.count
                line.append(index)
                next = waitsFor[index]
            }

            if let index = next, let loopStart = place[index] {
                let loop = Array(line[loopStart...])
                for (index, outcome) in zip(loop, trade(loop.map { moves[$0] }, perform: perform)) {
                    outcomes[index] = outcome
                }
                line.removeSubrange(loopStart...)
            }
            // The last one in line is headed for a free name, so it goes first.
            for index in line.reversed() {
                outcomes[index] = attempt(moves[index], perform: perform).map(Outcome.failed) ?? .moved
            }
        }

        return outcomes.map { $0! }     // Every index was the start of a line, or part of an earlier one.
    }

    // MARK: - One rename

    /// Returns why it did not happen, or `nil` when it did.
    private static func attempt(_ move: Move, perform: (URL, URL) throws -> Void) -> RenameFailure? {
        // A case-only rename of a file onto itself is not an existing destination.
        // `generatePreviews` makes the same exemption, and the two have to agree or
        // a green preview fails here.
        if FileManager.default.fileExists(atPath: move.target.path),
           !RenameService.isCaseOnlySelfRename(source: move.source, target: move.target) {
            return .targetFileExists
        }
        do {
            try perform(move.source, move.target)
            return nil
        } catch CocoaError.fileWriteFileExists {
            return .targetFileExists        // Taken since the check above.
        } catch {
            return .underlying(error.localizedDescription)
        }
    }

    /// Gives a file another name in the same folder, unless that name is taken.
    ///
    /// `FileManager.moveItem` looks whether the name is free and then renames, and a
    /// rename replaces whatever has taken the name in between. Two batches running
    /// over the same files lose some of them that way. Here the volume looks and
    /// renames in one step.
    private static func rename(_ source: URL, to target: URL) throws {
        let error = source.withUnsafeFileSystemRepresentation { from in
            target.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return EINVAL }
                return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
        let code: CocoaError.Code
        switch error {
        case 0: return
        // ExFAT and FAT32 cannot do it in one step.
        case ENOTSUP: return try FileManager.default.moveItem(at: source, to: target)
        case EEXIST: code = .fileWriteFileExists
        case ENOENT: code = .fileNoSuchFile
        case EPERM, EACCES: code = .fileWriteNoPermission
        case EROFS: code = .fileWriteVolumeReadOnly
        default: code = .fileWriteUnknown
        }
        throw CocoaError(code, userInfo: [
            NSFilePathErrorKey: source.path,
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(error)),
        ])
    }

    // MARK: - Files trading names in a circle

    /// Each file wants the current name of the next one, and the last wants the
    /// first one's. Either all of them get there or all of them keep their names.
    private static func trade(_ loop: [Move], perform: (URL, URL) throws -> Void) -> [Outcome] {
        let parked = parkingURL(for: loop[0].source)
        if let failure = attempt(Move(source: loop[0].source, target: parked), perform: perform) {
            return loop.indices.map { .failed($0 == 0 ? failure : .tradeFailed) }
        }

        // From the last to the second, each into the name just vacated, and then the
        // parked one into what the second left behind.
        var steps = loop.indices.dropFirst().reversed().map { (index: $0, move: loop[$0]) }
        steps.append((index: 0, move: Move(source: parked, target: loop[0].target)))

        var done: [(index: Int, move: Move)] = []
        for step in steps {
            guard let failure = attempt(step.move, perform: perform) else {
                done.append(step)
                continue
            }

            var outcomes = [Outcome](repeating: .failed(.tradeFailed), count: loop.count)
            outcomes[step.index] = .failed(failure)
            for earlier in done.reversed()
            where attempt(Move(source: earlier.move.target, target: earlier.move.source), perform: perform) != nil {
                outcomes[earlier.index] = .moved    // It could not go back, so it does have its new name.
            }
            if attempt(Move(source: parked, target: loop[0].source), perform: perform) != nil {
                outcomes[0] = .stranded(at: parked)
            }
            return outcomes
        }
        return loop.map { _ in .moved }
    }

    /// A free name beside the file, for the moment it steps aside.
    ///
    /// It starts with the file's own name, as much of it as fits, and is not
    /// hidden: should the app be killed right then, the file can still be found and
    /// recognised.
    private static func parkingURL(for url: URL) -> URL {
        var ending = "_jetiny-" + UUID().uuidString.prefix(8)
        if !url.pathExtension.isEmpty { ending += "." + url.pathExtension }

        var stem = url.deletingPathExtension().lastPathComponent
        while !stem.isEmpty, RenameService.isFileNameTooLong(stem + ending) { stem.removeLast() }
        return url.deletingLastPathComponent().appendingPathComponent(stem + ending)
    }
}

// MARK: - Comparing names

/// Tells whether two paths name the same file, following the rules of the volume
/// they are on: letter case counts only where the volume says so, Unicode
/// composition never does, and a folder can be reached through a symlink.
///
/// Only used to work out which file is waiting for which. Whether a name is really
/// free is always asked of the disk.
struct RenameNameKeys {
    private var folders: [URL: (path: String, isCaseSensitive: Bool)] = [:]

    mutating func key(for url: URL) -> String {
        let directory = url.deletingLastPathComponent()
        let folder: (path: String, isCaseSensitive: Bool)
        if let known = folders[directory] {
            folder = known
        } else {
            let values = try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            folder = (directory.resolvingSymlinksInPath().path, values?.volumeSupportsCaseSensitiveNames ?? false)
            folders[directory] = folder
        }

        let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        return folder.path + "/" + (folder.isCaseSensitive ? name : name.lowercased())
    }
}
