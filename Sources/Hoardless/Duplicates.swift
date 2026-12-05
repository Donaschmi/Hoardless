import SwiftUI
import AppKit
import QuickLook
import CryptoKit

/// Files with identical content.
struct DuplicateGroup: Identifiable, Sendable {
    let id: String
    let size: Int64
    var files: [FoundFile]

    /// Copies that take their own space. APFS clones of each other share their data, so together they count once.
    var distinctCopies: Int { Self.distinctCopies(files) }

    static func distinctCopies(_ files: [FoundFile]) -> Int {
        var clones = Set<Int64>()
        var count = 0
        for file in files {
            if let id = file.storage.contentID {
                if clones.insert(id).inserted { count += 1 }
            } else {
                count += 1
            }
        }
        return count
    }

    /// Space freed by keeping only one copy.
    var wasted: Int64 { size * Int64(max(distinctCopies - 1, 0)) }

    /// Space freed by trashing the selected files. At least one copy is always kept.
    func freed(selecting selection: Set<URL>) -> Int64 {
        let kept = files.filter { !selection.contains($0.url) }
        let keptCopies = max(Self.distinctCopies(kept), 1)
        return size * Int64(max(distinctCopies - keptCopies, 0))
    }

    /// True when this file shares its data with another file of the group (an APFS clone).
    func isClone(_ file: FoundFile) -> Bool {
        guard let id = file.storage.contentID else { return false }
        return files.contains { $0.url != file.url && $0.storage.contentID == id }
    }
}

enum DuplicateFinder {
    /// Groups files under `root` by identical content. Compares sizes first, then the first 64 KB,
    /// then a full SHA-256, so only real duplicates end up together.
    static func find(in root: URL, minSize: Int64, cancel: CancelFlag,
                     progress: @escaping @Sendable (String) -> Void) -> [DuplicateGroup] {
        progress(String(localized: "Listing files…"))
        let all = FileCollector.collect(in: root, minSize: minSize, cancel: cancel) { n in
            progress(String(localized: "Listing files… \(n.formatted()) items"))
        }
        return find(among: all, cancel: cancel, progress: progress)
    }

    /// Groups the given files by identical content.
    static func find(among all: [FoundFile], cancel: CancelFlag,
                     progress: @escaping @Sendable (String) -> Void) -> [DuplicateGroup] {
        // Hard links point at the same data; deleting one frees nothing, so keep one path per inode.
        let files = FileCollector.droppingHardLinks(all)

        let bySize = Dictionary(grouping: files, by: \.size).values.filter { $0.count > 1 }
        let candidates = bySize.reduce(0) { $0 + $1.count }
        progress(String(localized: "Comparing \(candidates.formatted()) files with matching sizes…"))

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
                    let group = DuplicateGroup(id: digest, size: sorted[0].size, files: sorted)
                    // Clones of one file already share their space: removing them frees nothing.
                    guard group.distinctCopies > 1 else { continue }
                    lock.lock()
                    groups.append(group)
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
    /// When the file list came from an earlier scan instead of a fresh one.
    @Published var reusedFrom: Date?

    private var flag: CancelFlag?

    init() {
        _ = NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { [weak self] note in
            let urls = Set(note.userInfo?[Trash.movedURLsKey] as? [URL] ?? [])
            Task { @MainActor in self?.forget(urls) }
        }
    }

    private func forget(_ moved: Set<URL>) {
        guard !moved.isEmpty else { return }
        groups = groups.compactMap { group in
            var g = group
            g.files.removeAll { moved.contains($0.url) }
            return g.files.count > 1 ? g : nil
        }
        selection.subtract(moved)
    }

    /// Adds the selected copies to the basket, always leaving at least one copy of each file out of it.
    func addSelectionToBasket() {
        let basket = CleanupBasket.shared
        var picked: [(url: URL, size: Int64)] = []
        var keptBack = 0
        for group in groups {
            let inBasket = group.files.filter { basket.contains($0.url) }.count
            var room = max(group.files.count - 1 - inBasket, 0)
            for file in group.files where selection.contains(file.url) && !basket.contains(file.url) {
                if room > 0 {
                    picked.append((file.url, file.size))
                    room -= 1
                } else {
                    keptBack += 1
                }
            }
        }
        basket.add(picked, source: "Duplicates")
        message = String(localized: "Added \(picked.count) file(s) to the basket.")
            + (keptBack > 0 ? " " + String(localized: "Kept \(keptBack) out so one copy of every file stays.") : "")
    }

    var totalWasted: Int64 { groups.reduce(0) { $0 + $1.wasted } }

    var selectedSize: Int64 {
        groups.reduce(0) { $0 + $1.freed(selecting: selection) }
    }

    /// Searches `folder`. Unless `fresh` is set, a recent scan from any screen is reused.
    func scan(fresh: Bool = false) {
        flag?.cancel()
        let flag = CancelFlag()
        self.flag = flag
        isScanning = true
        message = nil
        selection = []
        status = String(localized: "Listing files…")
        let folder = self.folder
        let minSize = self.minSize
        let box = WeakBox(self)
        let report: @Sendable (String) -> Void = { text in
            Task { @MainActor in box.value?.status = text }
        }
        Task {
            guard let listed = await IndexedFiles.files(in: folder, minSize: minSize, fresh: fresh, cancel: flag,
                                                        progress: { n in report(String(localized: "Listing files… \(n.formatted()) items")) }),
                  !flag.isCancelled else { return }
            let all = listed.files
            let found = await Task.detached(priority: .userInitiated) {
                DuplicateFinder.find(among: all, cancel: flag, progress: report)
            }.value
            guard !flag.isCancelled else { return }
            self.groups = found
            self.reusedFrom = listed.reusedFrom
            self.isScanning = false
            self.hasScanned = true
        }
    }

    func stop() {
        flag?.cancel()
        isScanning = false
    }

    /// Selects every copy except the oldest one in each group.
    /// Every copy except the oldest one in each group.
    private var allButOldest: Set<URL> { Set(groups.flatMap { $0.files.dropFirst().map(\.url) }) }

    /// True when exactly "all but oldest" is selected, so the button offers to clear it.
    var isAllButOldestSelected: Bool { !selection.isEmpty && selection == allButOldest }

    /// Selects every copy except the oldest one in each group, or clears the selection when that's already selected.
    func toggleAllButOldest() {
        selection = isAllButOldestSelected ? [] : allButOldest
    }

    /// True when, in this group, every copy but the oldest is selected and the oldest isn't.
    func isAllButOldestSelected(in group: DuplicateGroup) -> Bool {
        let rest = Set(group.files.dropFirst().map(\.url))
        return !rest.isEmpty && rest.isSubset(of: selection) && !selection.contains(group.files[0].url)
    }

    /// Same as `toggleAllButOldest`, for one group only.
    func toggleAllButOldest(in group: DuplicateGroup) {
        let all = Set(group.files.map(\.url))
        if isAllButOldestSelected(in: group) {
            selection.subtract(all)
        } else {
            selection.subtract(all)
            selection.formUnion(group.files.dropFirst().map(\.url))
        }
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
        var parts = [String(localized: "Moved \(result.moved.count) file(s) to the Trash.")]
        if skippedGroups > 0 { parts.append(String(localized: "Kept one copy in \(skippedGroups) group(s) where all copies were selected.")) }
        if !result.failed.isEmpty { parts.append(String(localized: "\(result.failed.count) could not be moved.")) }
        message = parts.joined(separator: " ")
    }
}

struct DuplicatesView: View {
    @ObservedObject var model: DuplicatesViewModel
    @State private var confirm = false
    @State private var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            FolderScanHeader(folder: model.folder, isScanning: model.isScanning, reusedFrom: model.reusedFrom,
                             onChange: { model.folder = $0; model.scan() },
                             onScan: { model.scan(fresh: true) }, onStop: { model.stop() })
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
        .quickLookPreview($preview)
        .confirmationDialog("Move \(model.selection.count) duplicate(s) (\(formatBytes(model.selectedSize))) to the Trash?",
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
                            row(file, clone: group.isClone(file))
                        }
                    } header: {
                        HStack {
                            Text("\(group.files.count) copies of \(group.files[0].name)").fontWeight(.semibold)
                            Spacer()
                            Button(model.isAllButOldestSelected(in: group) ? LocalizedStringKey("Deselect") : LocalizedStringKey("Keep Oldest Only")) {
                                model.toggleAllButOldest(in: group)
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help("Select every copy of this file except the oldest one, or clear them again.")
                            Pill(text: String(localized: "\(formatBytes(group.wasted)) wasted"), color: SidebarSection.duplicates.color)
                        }
                    }
                }
            }
        }
    }

    private func row(_ file: FoundFile, clone: Bool) -> some View {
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
            if clone {
                Label("Clone", systemImage: "link").font(.caption).foregroundStyle(.secondary)
                    .help("An APFS clone: it shares its data with another copy here, so removing it frees little or no space.")
            }
            Text(file.modified.formatted(date: .abbreviated, time: .omitted))
                .font(.caption).foregroundStyle(.secondary)
        }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(file.url) }
            Button("Quick Look") { preview = file.url }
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
            Button(model.isAllButOldestSelected ? LocalizedStringKey("Deselect All") : LocalizedStringKey("Select All but Oldest")) { model.toggleAllButOldest() }
                .disabled(model.groups.isEmpty || model.isScanning)
            AddToBasketButton(count: model.selection.count) { model.addSelectionToBasket() }
            Button("Move to Trash…", role: .destructive) { confirm = true }
                .buttonStyle(.trash)
                .disabled(model.selection.isEmpty || model.isScanning)
        }
        .padding(10)
    }
}
