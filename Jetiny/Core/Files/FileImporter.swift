import AppKit
import UniformTypeIdentifiers

/// Shared file-input plumbing: open panels and drag-and-drop decoding.
///
/// Shared so that every module decodes dropped files the same way, including the
/// guard against an empty provider list.
///
/// What deliberately stays in the modules: **de-duplication** — two lines against
/// a module's own item type. Walking directories is in `FileDiscovery`.
enum FileImporter {

    // MARK: - Open panels

    /// Present a file picker. Returns `nil` when the user cancels.
    /// Pass `allowedContentTypes: nil` to accept every file type.
    @MainActor
    static func pickFiles(allowedContentTypes: [UTType]?, message: String) -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if let allowedContentTypes {
            panel.allowedContentTypes = allowedContentTypes
        }
        panel.message = message

        guard panel.runModal() == .OK else { return nil }
        return panel.urls
    }

    /// Present a folder picker. Returns `nil` when the user cancels.
    @MainActor
    static func pickFolders(message: String) -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = message

        guard panel.runModal() == .OK else { return nil }
        // `panel.urls`, not `panel.url` — the latter yields only the first
        // selection and would silently drop the rest.
        return panel.urls
    }

    /// Present a single-file picker, e.g. choosing an overlay image asset.
    @MainActor
    static func pickSingleFile(allowedContentTypes: [UTType]?, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let allowedContentTypes {
            panel.allowedContentTypes = allowedContentTypes
        }
        panel.message = message

        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// Present a single-folder picker, e.g. choosing an output destination.
    @MainActor
    static func pickSingleFolder(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = message

        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    // MARK: - Drag and drop

    /// Decode dropped item providers into file URLs, loading them concurrently.
    /// Providers that do not carry a file URL are skipped.
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        guard !providers.isEmpty else { return [] }

        return await withTaskGroup(of: URL?.self) { group in
            for provider in providers {
                group.addTask { await loadURL(from: provider) }
            }
            var urls: [URL] = []
            for await url in group {
                if let url { urls.append(url) }
            }
            return urls
        }
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: url)
            }
        }
    }
}
