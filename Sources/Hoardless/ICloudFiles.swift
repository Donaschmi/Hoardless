import Foundation

/// iCloud Drive files that are downloaded can be removed from this Mac only: they stay in iCloud
/// and download again when opened. No deletion, nothing goes to the Trash.
enum ICloudFiles {
    private static let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]

    /// True when `url` is in iCloud Drive (including synced Desktop and Documents) and stored on this Mac.
    static func canRemoveDownload(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true else { return false }
        // Folders don't report a status; their files do.
        guard let status = values.ubiquitousItemDownloadingStatus else { return true }
        return status == .current || status == .downloaded
    }

    /// Asks iCloud to remove the local copies. Returns the items it accepted and the ones it refused.
    static func removeDownloads(_ urls: [URL]) -> (removed: [URL], failed: [Trash.Failure]) {
        var removed: [URL] = []
        var failed: [Trash.Failure] = []
        for url in urls {
            do {
                try FileManager.default.evictUbiquitousItem(at: url)
                removed.append(url)
            } catch {
                failed.append(Trash.Failure(url: url, message: error.localizedDescription))
            }
        }
        return (removed, failed)
    }
}
