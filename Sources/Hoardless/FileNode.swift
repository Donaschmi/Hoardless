import Foundation

/// One file or folder in a scanned tree. Sizes are on-disk (allocated) sizes.
// Built on background threads, then handed to the main thread and only touched there.
final class FileNode: Identifiable, Hashable, @unchecked Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    /// Space counted for this item. A hard link or clone already counted through another path counts 0.
    var size: Int64
    /// The file's own allocated size, even when its data is counted in another path.
    let allocated: Int64
    var children: [FileNode]
    weak var parent: FileNode?
    /// True when the folder could not be read (usually missing permissions).
    var isUnreadable = false
    /// True for a hard link or APFS clone: its data is also used by another file, so deleting
    /// this one alone may free less space. Shared data is counted in only one of the paths.
    var sharesStorage = false
    /// An app, library or other bundle that Finder shows as a single file.
    var isPackage = false
    var modified: Date = .distantPast
    var accessed: Date = .distantPast
    var storage = StorageInfo()
    /// Subfolders still being scanned. Only used while scanning.
    var pendingFolders = 0

    var id: URL { url }

    init(url: URL, isDirectory: Bool, size: Int64 = 0, children: [FileNode] = []) {
        self.url = url
        self.name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        self.isDirectory = isDirectory
        self.size = size
        self.allocated = size
        self.children = children
    }

    init(url: URL, name: String, isDirectory: Bool, size: Int64, allocated: Int64) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.allocated = allocated
        self.children = []
    }

    static func == (lhs: FileNode, rhs: FileNode) -> Bool { lhs.url == rhs.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }

    /// Path from the root down to this node.
    var ancestry: [FileNode] {
        var chain: [FileNode] = [self]
        var node = parent
        while let n = node {
            chain.insert(n, at: 0)
            node = n.parent
        }
        return chain
    }

    /// Detach this node from its parent and subtract its size from every ancestor.
    func removeFromTree() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        var node: FileNode? = parent
        while let n = node {
            n.size -= size
            node = n.parent
        }
        self.parent = nil
    }

    /// Counts this item (and everything inside it) as taking no space, e.g. after its iCloud download was removed.
    func markEmpty() {
        let removed = size
        var stack: [FileNode] = [self]
        while let node = stack.popLast() {
            node.size = 0
            stack.append(contentsOf: node.children)
        }
        var ancestor = parent
        while let n = ancestor {
            n.size -= removed
            ancestor = n.parent
        }
    }

    /// The node at `url` in this subtree, if it was scanned.
    func descendant(at url: URL) -> FileNode? {
        let mine = url.standardizedFileURL.pathComponents
        let base = self.url.standardizedFileURL.pathComponents
        guard mine.count >= base.count, Array(mine.prefix(base.count)) == base else { return nil }
        var node = self
        for name in mine.dropFirst(base.count) {
            guard let next = node.children.first(where: { $0.name == name }) else { return nil }
            node = next
        }
        return node
    }
}
