import Foundation

/// Identifies the data behind a file, so storage reached through several paths is counted once.
/// Hard links share an inode; APFS clones (Finder copies) share a content stream until one of them changes.
enum StorageKey: Hashable, Sendable {
    case inode(device: UInt64, inode: UInt64)
    case content(Int64)
}

/// What `lstat` and APFS say about how a file's data is shared.
struct StorageInfo: Hashable, Sendable {
    var device: UInt64 = 0
    var inode: UInt64 = 0
    var linkCount: Int = 1
    /// Set on APFS when the data may be shared with a clone.
    var contentID: Int64?

    /// True when deleting this path alone may free less than its size.
    var isShared: Bool { linkCount > 1 || contentID != nil }

    /// The key to count this data once by, or nil when nothing else can point at it.
    var key: StorageKey? {
        if linkCount > 1 { return .inode(device: device, inode: inode) }
        if let contentID { return .content(contentID) }
        return nil
    }

    static let resourceKeys: [URLResourceKey] = [.mayShareFileContentKey, .fileContentIdentifierKey]

    /// Reads the sharing info for `url`. `values` must have been fetched with `resourceKeys`.
    static func read(_ url: URL, values: URLResourceValues) -> StorageInfo {
        var info = StorageInfo()
        var st = stat()
        if lstat(url.path, &st) == 0 {
            info.device = UInt64(bitPattern: Int64(st.st_dev))
            info.inode = UInt64(st.st_ino)
            info.linkCount = Int(st.st_nlink)
        }
        if values.mayShareFileContent == true, let id = values.fileContentIdentifier {
            info.contentID = id
        }
        return info
    }
}

/// Remembers which shared data has already been counted. Safe to use from several threads.
final class SharedStorageTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var seen = Set<StorageKey>()

    /// Returns true the first time a key is seen, false after that.
    func claim(_ key: StorageKey) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return seen.insert(key).inserted
    }
}
