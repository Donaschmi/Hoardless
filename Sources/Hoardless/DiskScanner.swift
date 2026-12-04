import Foundation

/// Walks a folder recursively and builds a FileNode tree with sizes.
/// Runs synchronously; call it from a background task. Stops early when the task is cancelled.
final class DiskScanner {
    private let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .volumeIdentifierKey,
    ]
    private let onProgress: @Sendable (Int, String) -> Void
    private var filesScanned = 0
    private var rootVolume: (NSCopying & NSSecureCoding & NSObjectProtocol)?

    init(onProgress: @escaping @Sendable (Int, String) -> Void) {
        self.onProgress = onProgress
    }

    func scan(_ url: URL) -> FileNode {
        rootVolume = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let root = FileNode(url: url, isDirectory: true)
        scanDirectory(root)
        onProgress(filesScanned, url.path)
        return root
    }

    private func scanDirectory(_ node: FileNode) {
        if Task.isCancelled { return }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: node.url, includingPropertiesForKeys: keys, options: [])
        } catch {
            node.isUnreadable = true
            return
        }

        var total: Int64 = 0
        var children: [FileNode] = []
        children.reserveCapacity(entries.count)

        for entry in entries {
            if Task.isCancelled { break }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue } // never follow links

            filesScanned += 1
            if filesScanned % 2000 == 0 { onProgress(filesScanned, entry.path) }

            if values.isDirectory == true {
                // Stay on the same disk: skip other mounted volumes (e.g. /Volumes/*).
                if let rootVolume, let vol = values.volumeIdentifier, !rootVolume.isEqual(vol) { continue }
                let child = FileNode(url: entry, isDirectory: true)
                child.parent = node
                scanDirectory(child)
                total += child.size
                children.append(child)
            } else {
                let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                let child = FileNode(url: entry, isDirectory: false, size: size)
                child.parent = node
                total += size
                children.append(child)
            }
        }

        children.sort { $0.size > $1.size }
        node.children = children
        node.size = total
    }
}

/// Total on-disk size of a file or folder (used by the junk cleaner).
func allocatedSize(of url: URL) -> Int64 {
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
        if Task.isCancelled { break }
        guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
        total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
    }
    return total
}
