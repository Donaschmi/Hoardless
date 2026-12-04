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

    struct Failure: Identifiable {
        let url: URL
        let message: String
        var id: URL { url }
    }

    /// Moves the given items to the Trash. Returns the URLs that were moved and the ones that failed.
    static func move(_ urls: [URL]) -> (moved: [URL], failed: [Failure]) {
        var moved: [URL] = []
        var failed: [Failure] = []
        for url in urls {
            if isProtected(url) {
                failed.append(Failure(url: url, message: "Protected folder, skipped for safety."))
                continue
            }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                moved.append(url)
            } catch {
                failed.append(Failure(url: url, message: error.localizedDescription))
            }
        }
        if !moved.isEmpty {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .hoardlessDidTrash, object: nil)
            }
        }
        return (moved, failed)
    }
}
