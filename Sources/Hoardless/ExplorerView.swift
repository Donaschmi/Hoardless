import SwiftUI
import AppKit
import QuickLook

struct ExplorerView: View {
    @ObservedObject var model: ExplorerViewModel
    @State private var selection = Set<URL>()
    @State private var pendingTrash: [FileNode] = []
    @State private var showTrashConfirm = false
    @State private var preview: URL?

    var body: some View {
        Group {
            if model.isScanning {
                scanningView
            } else if let current = model.current {
                browser(current)
            } else {
                emptyView
            }
        }
        .navigationTitle("Disk Explorer")
        .toolbar {
            ToolbarItemGroup {
                if model.isScanning {
                    Button { model.stop() } label: { Label("Stop", systemImage: "stop.circle") }
                } else {
                    Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                        .disabled(model.root == nil)
                    Button { model.chooseFolder() } label: { Label("Choose Folder…", systemImage: "folder") }
                }
            }
        }
        .confirmationDialog(trashTitle, isPresented: $showTrashConfirm) {
            Button("Move to Trash", role: .destructive) {
                model.trash(pendingTrash)
                selection.subtract(pendingTrash.map(\.url))
                pendingTrash = []
            }
            Button("Cancel", role: .cancel) { pendingTrash = [] }
        } message: {
            Text("You can put items back from the Trash until you empty it.")
        }
        .onChange(of: model.current) { _ in selection = [] }
        .quickLookPreview($preview)
        .background {
            QuickLookShortcut(preview: $preview, selected: model.nodes(for: selection).first?.url)
        }
    }

    private var trashTitle: String {
        let size = pendingTrash.reduce(0) { $0 + $1.size }
        if pendingTrash.count == 1 {
            return String(localized: "Move “\(pendingTrash[0].name)” (\(formatBytes(size))) to the Trash?")
        }
        return String(localized: "Move \(pendingTrash.count) items (\(formatBytes(size))) to the Trash?")
    }

    private func askTrash(_ nodes: [FileNode]) {
        guard !nodes.isEmpty else { return }
        pendingTrash = nodes
        showTrashConfirm = true
    }

    // MARK: States

    private var emptyView: some View {
        VStack(spacing: 0) {
            EmptyState(section: .explorer, title: "See what is taking up space",
                       message: "Scan a folder to see the biggest files and folders inside it, as a colorful map.") {
                Button("Scan Home Folder") { model.scanHome() }.buttonStyle(.gradient(.explorer))
                Button("Choose Folder…") { model.chooseFolder() }.controlSize(.large)
            }
            Label("Tip: give Hoardless Full Disk Access in System Settings › Privacy & Security for complete results.",
                  systemImage: "lightbulb.fill")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.bottom, 20)
        }
    }

    private var scanningView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small).tint(SidebarSection.explorer.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scanning… \(model.filesScanned.formatted()) items").font(.headline)
                    Text(model.currentPath).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if !model.liveItems.isEmpty {
                    Pill(text: String(localized: "\(formatBytes(model.liveNode.size)) so far"), color: SidebarSection.explorer.color)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            if model.liveItems.isEmpty {
                ProgressView().controlSize(.large).tint(SidebarSection.explorer.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Folders appear as soon as they are fully scanned.
                TreemapView(node: model.liveNode, selection: [], onSelect: { _ in }, onOpen: { _ in })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                Text("Folders appear here as soon as they're done. You can browse once the scan finishes.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Browser

    private func browser(_ current: FileNode) -> some View {
        VStack(spacing: 0) {
            breadcrumb(current)
            Divider()
            VSplitView {
                TreemapView(node: current, selection: selection,
                            onSelect: { selection = [$0.url] },
                            onOpen: { model.open($0) })
                    .frame(minHeight: 160, idealHeight: 260)
                    .id(model.revision)
                fileList(current)
                    .frame(minHeight: 200)
            }
            Divider()
            bottomBar(current)
        }
    }

    private func breadcrumb(_ current: FileNode) -> some View {
        HStack(spacing: 4) {
            Button { model.goUp() } label: { Image(systemName: "chevron.up") }
                .disabled(current.parent == nil)
                .help("Up one level")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(current.ancestry, id: \.url) { node in
                        if node !== current.ancestry.first { Image(systemName: "chevron.right").font(.caption2) }
                        Button(node.name) { model.current = node }
                            .buttonStyle(.plain)
                            .fontWeight(node === current ? .semibold : .regular)
                    }
                }
            }
            Spacer()
            if let reused = model.reusedFrom {
                Button {
                    model.rescan()
                } label: {
                    Label("Scanned \(reused.formatted(.relative(presentation: .named)))", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.link)
                .font(.caption)
                .help("These results come from an earlier scan. Click to scan again.")
            }
            Pill(text: formatBytes(current.size), color: SidebarSection.explorer.color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func fileList(_ current: FileNode) -> some View {
        List(selection: $selection) {
            ForEach(current.children.indices, id: \.self) { index in
                let child = current.children[index]
                FileRow(node: child, parentSize: current.size, colorIndex: index)
                    .tag(child.url)
            }
        }
        .id(model.revision)
        .contextMenu(forSelectionType: URL.self) { ids in
            let nodes = model.nodes(for: ids)
            Button("Open") { if let n = nodes.first { model.open(n) } }.disabled(nodes.count != 1)
            Button("Quick Look") { preview = nodes.first?.url }.disabled(nodes.isEmpty)
            Button("Show in Finder") { model.reveal(nodes) }
            if !nodes.isEmpty && nodes.allSatisfy({ ICloudFiles.canRemoveDownload($0.url) }) {
                Button("Remove Download (Keep in iCloud)") { model.removeDownloads(nodes) }
            }
            Divider()
            Button("Add to Basket") { model.addToBasket(nodes) }.disabled(nodes.isEmpty)
            Button("Move to Trash…") { askTrash(nodes) }
        } primaryAction: { ids in
            if let node = model.nodes(for: ids).first { model.open(node) }
        }
        .onDeleteCommand { askTrash(model.nodes(for: selection)) }
    }

    private func bottomBar(_ current: FileNode) -> some View {
        let selected = model.nodes(for: selection)
        let size = selected.reduce(0) { $0 + $1.size }
        return HStack {
            if let failure = model.failures.first {
                Label("Couldn't move \(failure.url.lastPathComponent): \(failure.message)",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(1)
            } else if selected.isEmpty {
                Text("\(current.children.count) items. Double-click a folder to open it.")
                    .foregroundStyle(.secondary)
            } else {
                Text("\(selected.count) selected, \(formatBytes(size))")
            }
            Spacer()
            Button("Show in Finder") { model.reveal(selected) }.disabled(selected.isEmpty)
            AddToBasketButton(count: selected.count) { model.addToBasket(selected) }
            Button("Move to Trash…", role: .destructive) { askTrash(selected) }
                .buttonStyle(.trash)
                .disabled(selected.isEmpty)
        }
        .padding(10)
    }
}

struct FileRow: View {
    let node: FileNode
    let parentSize: Int64
    var colorIndex = 0

    var body: some View {
        let pair = Theme.palette[colorIndex % Theme.palette.count]
        return HStack(spacing: 8) {
            Circle().fill(pair.1).frame(width: 8, height: 8)
            Image(nsImage: NSWorkspace.shared.icon(forFile: node.url.path))
                .resizable().frame(width: 18, height: 18)
            Text(node.name).lineLimit(1).truncationMode(.middle)
            if node.isUnreadable {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    .help("No permission to read this folder")
            }
            if node.sharesStorage {
                Image(systemName: "link").foregroundStyle(.secondary)
                    .help("Hard link or clone: another file uses the same data, so it is counted only once and deleting this alone may free less space.")
            }
            Spacer()
            SizeBar(fraction: parentSize > 0 ? Double(node.size) / Double(parentSize) : 0,
                    colors: [pair.0, pair.1])
                .frame(width: 120)
            Text(formatBytes(node.size))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
    }
}
