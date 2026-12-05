import Foundation

/// One file or folder in a scanned tree. Sizes are on-disk (allocated) sizes.
// Built on a background thread, then handed to the main thread and only touched there.
final class FileNode: Identifiable, Hashable, @unchecked Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    var size: Int64
    var children: [FileNode]
    weak var parent: FileNode?
    /// True when the folder could not be read (usually missing permissions).
    var isUnreadable = false
    /// True for a hard link or APFS clone: its data is also used by another file, so deleting
    /// this one alone may free less space. Shared data is counted in only one of the paths.
    var sharesStorage = false

    var id: URL { url }

    init(url: URL, isDirectory: Bool, size: Int64 = 0, children: [FileNode] = []) {
        self.url = url
        self.name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        self.isDirectory = isDirectory
        self.size = size
        self.children = children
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
}
