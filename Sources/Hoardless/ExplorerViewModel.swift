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

    private var scanTask: Task<Void, Never>?
    private var scanWork: Task<FileNode?, Never>?

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK, let url = panel.url {
            scan(url)
        }
    }

    func scanHome() {
        scan(FileManager.default.homeDirectoryForCurrentUser)
    }

    func rescan() {
        if let url = root?.url { scan(url) }
    }

    func scan(_ url: URL) {
        scanTask?.cancel()
        scanWork?.cancel()
        isScanning = true
        filesScanned = 0
        currentPath = url.path
        failures = []

        let box = WeakBox(self)

        let report: @Sendable (Int, String) -> Void = { count, path in
            Task { @MainActor in
                box.value?.filesScanned = count
                box.value?.currentPath = path
            }
        }

        // Detached so the scan runs off the main thread; cancelled explicitly in stop().
        let work = Task.detached(priority: .userInitiated) { () -> FileNode? in
            let scanner = DiskScanner(onProgress: report)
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
            }
            self.isScanning = false
        }
    }

    func stop() {
        scanWork?.cancel()
        scanWork = nil
        scanTask?.cancel()
        scanTask = nil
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

    func nodes(for ids: Set<URL>) -> [FileNode] {
        (current?.children ?? []).filter { ids.contains($0.url) }
    }
}
