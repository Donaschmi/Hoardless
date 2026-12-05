import Foundation

/// The latest folder scan, shared by every screen. A scan made in one screen (say, Disk Explorer)
/// lets Large & Old Files, Duplicates and Similar Photos start right away instead of walking
/// the disk again. Results are reused for `maxAge`; every screen can force a fresh scan.
@MainActor
final class ScanIndex {
    static let shared = ScanIndex()

    /// How long a scan is reused before screens scan again on their own.
    static let maxAge: TimeInterval = 15 * 60

    private(set) var root: FileNode?
    private(set) var date: Date?

    private init() {
        _ = NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { note in
            let urls = note.userInfo?[Trash.movedURLsKey] as? [URL] ?? []
            Task { @MainActor in ScanIndex.shared.remove(urls) }
        }
    }

    /// Shares a finished scan. When a recent scan already covers this folder, the new results either
    /// replace that part of the tree (`graft`) or are left out so the bigger scan stays available.
    func store(_ tree: FileNode, graft: Bool) {
        guard let root, let date, Date().timeIntervalSince(date) < Self.maxAge,
              tree.url.standardizedFileURL != root.url.standardizedFileURL,
              tree.descendant(at: root.url) == nil
        else {
            // Nothing recent, the same folder, or a folder that contains the old one: replace it.
            self.root = tree
            self.date = Date()
            return
        }
        guard let old = root.descendant(at: tree.url) else {
            // An unrelated folder: the newest scan wins.
            self.root = tree
            self.date = Date()
            return
        }
        guard graft, let parent = old.parent,
              let index = parent.children.firstIndex(where: { $0 === old }) else { return }
        parent.children[index] = tree
        tree.parent = parent
        let delta = tree.size - old.size
        var node: FileNode? = parent
        while let n = node {
            n.size += delta
            node = n.parent
        }
        old.parent = nil
    }

    func invalidate() {
        root = nil
        date = nil
    }

    /// The scanned node for `url`, when a recent scan covers it.
    func node(for url: URL) -> FileNode? {
        guard let root, let date, Date().timeIntervalSince(date) < Self.maxAge else { return nil }
        let node = root.descendant(at: url)
        return node?.isUnreadable == true ? nil : node
    }

    /// Takes items that were moved to the Trash out of the tree.
    func remove(_ urls: [URL]) {
        guard let root else { return }
        for url in urls {
            root.descendant(at: url)?.removeFromTree()
        }
    }
}

/// Lists files for the file-based screens, from the shared scan when possible.
enum IndexedFiles {
    struct Result {
        let files: [FoundFile]
        /// When the reused scan was made, or nil for a fresh scan.
        let reusedFrom: Date?
    }

    /// Files of at least `minSize` under `folder`. Uses the shared scan unless `fresh` is set or it is too old,
    /// otherwise scans (and shares the result). Returns nil when cancelled.
    @MainActor
    static func files(in folder: URL, minSize: Int64, fresh: Bool, cancel: CancelFlag,
                      progress: @escaping @Sendable (Int) -> Void) async -> Result? {
        if !fresh, let node = ScanIndex.shared.node(for: folder) {
            return Result(files: FileCollector.files(in: node, minSize: minSize), reusedFrom: ScanIndex.shared.date)
        }
        guard let tree = await Self.tree(for: folder, fresh: true, cancel: cancel, progress: progress) else { return nil }
        return Result(files: FileCollector.files(in: tree, minSize: minSize), reusedFrom: nil)
    }

    /// The scanned tree of `folder`, from the shared scan when possible. Returns nil when cancelled.
    @MainActor
    static func tree(for folder: URL, fresh: Bool, cancel: CancelFlag,
                     progress: @escaping @Sendable (Int) -> Void) async -> FileNode? {
        if !fresh, let node = ScanIndex.shared.node(for: folder) { return node }
        let tree = await Task.detached(priority: .userInitiated) { () -> FileNode? in
            let scanner = DiskScanner(cancel: cancel, onProgress: { count, _ in progress(count) })
            let root = scanner.scan(folder)
            return scanner.isCancelled ? nil : root
        }.value
        guard let tree, !cancel.isCancelled else { return nil }
        ScanIndex.shared.store(tree, graft: true)
        return tree
    }
}
