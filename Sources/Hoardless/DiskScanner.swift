import Foundation

/// Thread-safe flag used to stop work running on GCD threads, where Task.isCancelled is not visible.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

/// Thread-safe counter for progress reporting.
final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// Adds one and returns the new value.
    func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
}

/// Walks a folder recursively and builds a FileNode tree with sizes.
/// The first levels of folders are scanned in parallel, which is much faster on SSDs.
/// Runs synchronously; call it from a background task and use `cancel()` to stop it.
final class DiskScanner: @unchecked Sendable {
    private let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .volumeIdentifierKey,
    ] + StorageInfo.resourceKeys
    /// How many folder levels below the root get scanned in parallel.
    private let parallelDepth = 2
    private let onProgress: @Sendable (Int, String) -> Void
    private let counter = ProgressCounter()
    private let flag = CancelFlag()
    /// Hard links and clones are counted once, in whichever path is found first.
    private let shared = SharedStorageTracker()
    private var rootVolume: (NSCopying & NSSecureCoding & NSObjectProtocol)?

    init(onProgress: @escaping @Sendable (Int, String) -> Void) {
        self.onProgress = onProgress
    }

    func cancel() { flag.cancel() }
    var isCancelled: Bool { flag.isCancelled }

    func scan(_ url: URL) -> FileNode {
        rootVolume = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let root = FileNode(url: url, isDirectory: true)
        scanDirectory(root, depth: 0)
        onProgress(counter.value, url.path)
        return root
    }

    private func scanDirectory(_ node: FileNode, depth: Int) {
        if flag.isCancelled { return }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: node.url, includingPropertiesForKeys: keys, options: [])
        } catch {
            node.isUnreadable = true
            return
        }

        var files: [FileNode] = []
        var folders: [FileNode] = []

        for entry in entries {
            if flag.isCancelled { break }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue } // never follow links

            let n = counter.increment()
            if n % 2000 == 0 { onProgress(n, entry.path) }

            if values.isDirectory == true {
                // Stay on the same disk: skip other mounted volumes (e.g. /Volumes/*).
                if let rootVolume, let vol = values.volumeIdentifier, !rootVolume.isEqual(vol) { continue }
                let child = FileNode(url: entry, isDirectory: true)
                child.parent = node
                folders.append(child)
            } else {
                var size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                let storage = StorageInfo.read(entry, values: values)
                if let key = storage.key, !shared.claim(key) {
                    size = 0 // already counted through another path
                }
                let child = FileNode(url: entry, isDirectory: false, size: size)
                child.sharesStorage = storage.isShared
                child.parent = node
                files.append(child)
            }
        }

        if depth < parallelDepth && folders.count > 1 {
            // Each child folder is its own subtree, so they can be filled in concurrently.
            DispatchQueue.concurrentPerform(iterations: folders.count) { index in
                scanDirectory(folders[index], depth: depth + 1)
            }
        } else {
            for folder in folders {
                scanDirectory(folder, depth: depth + 1)
            }
        }

        var children = files + folders
        children.sort { $0.size > $1.size }
        node.children = children
        node.size = children.reduce(0) { $0 + $1.size }
    }
}

/// Total on-disk size of a file or folder.
func allocatedSize(of url: URL, cancel: CancelFlag? = nil) -> Int64 {
    let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
    guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
    if values.isDirectory != true {
        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }
    guard let enumerator = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
    else { return 0 }
    var total: Int64 = 0
    for case let file as URL in enumerator {
        if cancel?.isCancelled == true || Task.isCancelled { break }
        guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
        total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
    }
    return total
}

/// Holds a weak reference that can be handed to background progress callbacks.
final class WeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T) { self.value = value }
}
