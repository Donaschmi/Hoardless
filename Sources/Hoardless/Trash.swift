import Foundation

/// Everything Hoardless deletes goes to the Trash, so it can always be put back.
enum Trash {
    /// Folders that must never be trashed as a whole.
    static func isProtected(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let exact: Set<String> = [
            "/", "/Applications", "/Library", "/System", "/Users", "/Volumes",
            "/bin", "/sbin", "/usr", "/etc", "/var", "/private", "/opt", "/cores",
            home,
            home + "/Library", home + "/Library/Caches", home + "/Library/Logs",
            home + "/Library/Application Support", home + "/Library/Preferences",
            home + "/Library/Containers", home + "/Library/Mobile Documents",
            home + "/Documents", home + "/Desktop", home + "/Downloads",
            home + "/Pictures", home + "/Movies", home + "/Music", home + "/Applications",
            home + "/.Trash",
        ]
        if exact.contains(path) { return true }
        if path == Bundle.main.bundleURL.standardizedFileURL.path { return true }
        if path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") {
            return true
        }
        return false
    }

    /// userInfo key of `.hoardlessDidTrash`: the [URL] that were moved.
    static let movedURLsKey = "movedURLs"

    struct Failure: Identifiable {
        let url: URL
        let message: String
        var id: URL { url }
    }

    /// Moves the given items to the Trash and records them in the cleanup history.
    /// `sizes` (when known) are saved with the history. Returns the URLs that were moved and the ones that failed.
    static func move(_ urls: [URL], sizes: [URL: Int64] = [:], reason: String = "") -> (moved: [URL], failed: [Failure]) {
        var moved: [URL] = []
        var failed: [Failure] = []
        var records: [HistoryEntry] = []
        for url in urls {
            if isProtected(url) {
                failed.append(Failure(url: url, message: String(localized: "Protected folder, skipped for safety.")))
                continue
            }
            do {
                var trashed: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
                moved.append(url)
                records.append(HistoryEntry(original: url, trashed: trashed as URL?,
                                            size: sizes[url] ?? 0, reason: reason))
            } catch {
                failed.append(Failure(url: url, message: error.localizedDescription))
            }
        }
        if !moved.isEmpty {
            let entries = records
            let movedURLs = moved
            Task { @MainActor in
                HistoryStore.shared.add(entries)
                NotificationCenter.default.post(name: .hoardlessDidTrash, object: nil,
                                                userInfo: [Trash.movedURLsKey: movedURLs])
            }
        }
        return (moved, failed)
    }
}
