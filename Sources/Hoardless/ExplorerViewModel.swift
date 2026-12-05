import SwiftUI
import AppKit

@MainActor
final class ExplorerViewModel: ObservableObject {
    @Published var root: FileNode?
    @Published var current: FileNode?
    @Published var isScanning = false
    @Published var filesScanned = 0
    @Published var currentPath = ""
    @Published var failures: [Trash.Failure] = []
    /// Bumped whenever the tree changes in place, so views redraw.
    @Published var revision = 0
    /// Items of the folder being scanned whose size is already final, biggest first, shown while scanning.
    @Published var liveItems: [FileNode] = []
    /// When the shown results came from an earlier scan (made in this or another screen).
    @Published var reusedFrom: Date?

    private var scanTask: Task<Void, Never>?

    init() {
        // Items trashed from another screen (or the basket) leave this tree too.
        _ = NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { [weak self] note in
            let urls = note.userInfo?[Trash.movedURLsKey] as? [URL] ?? []
            Task { @MainActor in self?.forget(urls) }
        }
    }

    private func forget(_ urls: [URL]) {
        guard let root, !urls.isEmpty else { return }
        var changed = false
        for url in urls {
            if let node = root.descendant(at: url), node !== root {
                node.removeFromTree()
                changed = true
            }
        }
        if changed { revision += 1 }
    }

    func addToBasket(_ nodes: [FileNode]) {
        CleanupBasket.shared.add(nodes.map { ($0.url, $0.size) }, source: "Disk Explorer")
    }
    private var scanWork: Task<FileNode?, Never>?

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Scan")
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK, let url = panel.url {
            scan(url)
        }
    }

    func scanHome() {
        scan(FileManager.default.homeDirectoryForCurrentUser, fresh: false)
    }

    func rescan() {
        if let url = root?.url { scan(url) }
    }

    /// Scans `url`. Unless `fresh` is set, a recent scan of exactly this folder is reused.
    func scan(_ url: URL, fresh: Bool = true) {
        scanTask?.cancel()
        scanWork?.cancel()
        failures = []

        if !fresh, let cached = ScanIndex.shared.node(for: url), cached === ScanIndex.shared.root {
            root = cached
            current = cached
            reusedFrom = ScanIndex.shared.date
            isScanning = false
            revision += 1
            return
        }

        isScanning = true
        filesScanned = 0
        currentPath = url.path
        liveItems = []
        reusedFrom = nil

        let box = WeakBox(self)

        let report: @Sendable (Int, String) -> Void = { count, path in
            Task { @MainActor in
                box.value?.filesScanned = count
                box.value?.currentPath = path
            }
        }
        let live: @Sendable ([FileNode]) -> Void = { items in
            Task { @MainActor in
                guard let model = box.value, model.isScanning else { return }
                model.liveItems = (model.liveItems + items).sorted { $0.size > $1.size }
            }
        }

        // Detached so the scan runs off the main thread; cancelled explicitly in stop().
        let work = Task.detached(priority: .userInitiated) { () -> FileNode? in
            let scanner = DiskScanner(onProgress: report, onTopLevelItems: live)
            let node = await withTaskCancellationHandler {
                scanner.scan(url)
            } onCancel: {
                scanner.cancel()
            }
            return scanner.isCancelled ? nil : node
        }
        scanWork = work

        scanTask = Task { [weak self] in
            let result = await work.value
            guard let self, !Task.isCancelled else { return }
            if let result {
                self.root = result
                self.current = result
                ScanIndex.shared.store(result, graft: false)
            }
            self.liveItems = []
            self.isScanning = false
        }
    }

    func stop() {
        scanWork?.cancel()
        scanWork = nil
        scanTask?.cancel()
        scanTask = nil
        liveItems = []
        isScanning = false
    }

    func open(_ node: FileNode) {
        if node.isDirectory && !node.children.isEmpty {
            current = node
        } else {
            NSWorkspace.shared.open(node.url)
        }
    }

    func goUp() {
        if let parent = current?.parent { current = parent }
    }

    func reveal(_ nodes: [FileNode]) {
        NSWorkspace.shared.activateFileViewerSelecting(nodes.map(\.url))
    }

    func trash(_ nodes: [FileNode]) {
        let sizes = Dictionary(nodes.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
        let result = Trash.move(nodes.map(\.url), sizes: sizes, reason: "Disk Explorer")
        let moved = Set(result.moved)
        for node in nodes where moved.contains(node.url) {
            node.removeFromTree()
        }
        failures = result.failed
        revision += 1
    }

    /// Placeholder node holding the items finished so far, for the live treemap.
    var liveNode: FileNode {
        let node = FileNode(url: URL(fileURLWithPath: currentPath), isDirectory: true)
        node.children = liveItems
        node.size = liveItems.reduce(0) { $0 + $1.size }
        return node
    }

    /// Removes the local copies of iCloud Drive items; they stay in iCloud.
    func removeDownloads(_ nodes: [FileNode]) {
        let result = ICloudFiles.removeDownloads(nodes.map(\.url))
        let removed = Set(result.removed)
        for node in nodes where removed.contains(node.url) {
            node.markEmpty()
        }
        failures = result.failed
        revision += 1
    }

    func nodes(for ids: Set<URL>) -> [FileNode] {
        (current?.children ?? []).filter { ids.contains($0.url) }
    }
}
