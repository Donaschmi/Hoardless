import SwiftUI
import AppKit
import CryptoKit

/// Files with identical content.
struct DuplicateGroup: Identifiable, Sendable {
    let id: String
    let size: Int64
    var files: [FoundFile]

    /// Space freed by keeping only one copy.
    var wasted: Int64 { size * Int64(max(files.count - 1, 0)) }
}

enum DuplicateFinder {
    /// Groups files under `root` by identical content. Compares sizes first, then the first 64 KB,
    /// then a full SHA-256, so only real duplicates end up together.
    static func find(in root: URL, minSize: Int64, cancel: CancelFlag,
                     progress: @escaping @Sendable (String) -> Void) -> [DuplicateGroup] {
        progress("Listing files…")
        let all = FileCollector.collect(in: root, minSize: minSize, cancel: cancel) { n in
            progress("Listing files… \(n.formatted()) items")
        }

        // Hard links point at the same data; deleting one frees nothing, so keep one per inode.
        var seenInodes = Set<UInt64>()
        let files = all.filter { $0.inode == 0 || seenInodes.insert($0.inode).inserted }

        let bySize = Dictionary(grouping: files, by: \.size).values.filter { $0.count > 1 }
        let candidates = bySize.reduce(0) { $0 + $1.count }
        progress("Comparing \(candidates.formatted()) files with matching sizes…")

        let lock = NSLock()
        var groups: [DuplicateGroup] = []
        let sizeGroups = Array(bySize)

        DispatchQueue.concurrentPerform(iterations: sizeGroups.count) { index in
            if cancel.isCancelled { return }
            let sameSize = sizeGroups[index]
            // Quick pass on the start of each file.
            let byHead = Dictionary(grouping: sameSize) { contentHash($0.url, limit: 64 * 1024) ?? UUID().uuidString }
            for headGroup in byHead.values where headGroup.count > 1 {
                if cancel.isCancelled { return }
                let byFull = Dictionary(grouping: headGroup) { contentHash($0.url, limit: nil) ?? UUID().uuidString }
                for (digest, same) in byFull where same.count > 1 {
                    let sorted = same.sorted { $0.modified < $1.modified }
                    lock.lock()
                    groups.append(DuplicateGroup(id: digest, size: sorted[0].size, files: sorted))
                    lock.unlock()
                }
            }
        }
        return groups.sorted { $0.wasted > $1.wasted }
    }

    /// SHA-256 of the file's first `limit` bytes, or the whole file when limit is nil.
    static func contentHash(_ url: URL, limit: Int?) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        let chunk = 1 << 20
        while remaining > 0 {
            let data: Data?
            do {
                data = try handle.read(upToCount: min(chunk, remaining))
            } catch {
                return nil
            }
            guard let data, !data.isEmpty else { break }
            hasher.update(data: data)
            remaining -= data.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class DuplicatesViewModel: ObservableObject {
    static let sizeOptions: [Int64] = [100_000, 1_000_000, 10_000_000, 100_000_000]

    @Published var folder = FileManager.default.homeDirectoryForCurrentUser
    @Published var minSize: Int64 = 1_000_000
    @Published var groups: [DuplicateGroup] = []
    @Published var selection = Set<URL>()
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var status = ""
    @Published var message: String?

    private var flag: CancelFlag?

    var totalWasted: Int64 { groups.reduce(0) { $0 + $1.wasted } }

    var selectedSize: Int64 {
        groups.flatMap(\.files).filter { selection.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    func scan() {
        flag?.cancel()
        let flag = CancelFlag()
        self.flag = flag
        isScanning = true
        message = nil
        selection = []
        let folder = self.folder
        let minSize = self.minSize
        let box = WeakBox(self)
        let report: @Sendable (String) -> Void = { text in
            Task { @MainActor in box.value?.status = text }
        }
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                DuplicateFinder.find(in: folder, minSize: minSize, cancel: flag, progress: report)
            }.value
            guard !flag.isCancelled else { return }
            self.groups = found
            self.isScanning = false
            self.hasScanned = true
        }
    }

    func stop() {
        flag?.cancel()
        isScanning = false
    }

    /// Selects every copy except the oldest one in each group.
    func selectAllButOldest() {
        selection = Set(groups.flatMap { $0.files.dropFirst().map(\.url) })
    }

    func toggle(_ url: URL) {
        if selection.contains(url) { selection.remove(url) } else { selection.insert(url) }
    }

    func trashSelected() {
        // Never remove every copy of a file.
        var allowed: [URL] = []
        var skippedGroups = 0
        for group in groups {
            let chosen = group.files.filter { selection.contains($0.url) }.map(\.url)
            if chosen.count == group.files.count {
                skippedGroups += 1
                allowed.append(contentsOf: chosen.dropFirst())
            } else {
                allowed.append(contentsOf: chosen)
            }
        }
        let sizes = Dictionary(groups.flatMap(\.files).map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
        let result = Trash.move(allowed, sizes: sizes, reason: "Duplicates")
        let moved = Set(result.moved)
        groups = groups.compactMap { group in
            var g = group
            g.files.removeAll { moved.contains($0.url) }
            return g.files.count > 1 ? g : nil
        }
        selection.subtract(moved)
        var parts = ["Moved \(result.moved.count) file\(result.moved.count == 1 ? "" : "s") to the Trash."]
        if skippedGroups > 0 { parts.append("Kept one copy in \(skippedGroups) group\(skippedGroups == 1 ? "" : "s") where all copies were selected.") }
        if !result.failed.isEmpty { parts.append("\(result.failed.count) could not be moved.") }
        message = parts.joined(separator: " ")
    }
}

struct DuplicatesView: View {
    @ObservedObject var model: DuplicatesViewModel
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            FolderScanHeader(folder: model.folder, isScanning: model.isScanning,
                             onChange: { model.folder = $0; model.scan() },
                             onScan: { model.scan() }, onStop: { model.stop() })
            HStack {
                Picker("Ignore files smaller than", selection: $model.minSize) {
                    ForEach(DuplicatesViewModel.sizeOptions, id: \.self) { Text(formatBytes($0)).tag($0) }
                }
                .frame(width: 280)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            Divider()
            content
            Divider()
            bottomBar
        }
        .navigationTitle("Duplicates")
        .confirmationDialog("Move \(model.selection.count) duplicate\(model.selection.count == 1 ? "" : "s") (\(formatBytes(model.selectedSize))) to the Trash?",
                            isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) { model.trashSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("At least one copy of every file is always kept.")
        }
    }

    @ViewBuilder private var content: some View {
        if model.isScanning {
            VStack(spacing: 8) {
                ProgressView().controlSize(.large).tint(SidebarSection.duplicates.color)
                Text(model.status).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !model.hasScanned {
            EmptyState(section: .duplicates, title: "Find identical copies of files",
                       message: "Files are compared by their content, not their name. One copy is always kept.") {
                Button("Scan Home Folder") { model.scan() }.buttonStyle(.gradient(.duplicates))
            }
        } else if model.groups.isEmpty {
            EmptyState(section: .duplicates, title: "No duplicates found 🎉",
                       message: "Every file in this folder is one of a kind.") { EmptyView() }
        } else {
            List {
                ForEach(model.groups) { group in
                    Section {
                        ForEach(group.files) { file in
                            row(file)
                        }
                    } header: {
                        HStack {
                            Text("\(group.files.count) copies of \(group.files[0].name)").fontWeight(.semibold)
                            Spacer()
                            Pill(text: "\(formatBytes(group.wasted)) wasted", color: SidebarSection.duplicates.color)
                        }
                    }
                }
            }
        }
    }

    private func row(_ file: FoundFile) -> some View {
        let isOn = Binding(get: { model.selection.contains(file.url) }, set: { _ in model.toggle(file.url) })
        return HStack(spacing: 8) {
            Toggle("", isOn: isOn).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                .resizable().frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1)
                Text(file.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            Text(file.modified.formatted(date: .abbreviated, time: .omitted))
                .font(.caption).foregroundStyle(.secondary)
        }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(file.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
        }
    }

    private var bottomBar: some View {
        HStack {
            if let message = model.message {
                Label(message, systemImage: "checkmark.circle").lineLimit(2)
            } else if model.hasScanned && !model.isScanning {
                Text("\(model.groups.count) groups, \(formatBytes(model.totalWasted)) could be freed")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Select All but Oldest") { model.selectAllButOldest() }
                .disabled(model.groups.isEmpty || model.isScanning)
            Button("Move to Trash…", role: .destructive) { confirm = true }
                .buttonStyle(.trash)
                .disabled(model.selection.isEmpty || model.isScanning)
        }
        .padding(10)
    }
}
