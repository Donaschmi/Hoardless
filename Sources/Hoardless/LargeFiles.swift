import SwiftUI
import AppKit
import QuickLook

@MainActor
final class LargeFilesViewModel: ObservableObject {
    static let sizeOptions: [Int64] = [10, 50, 100, 500, 1000].map { $0 * 1_000_000 }
    /// Months without being changed or opened. 0 means any age.
    static let ageOptions: [Int] = [0, 1, 6, 12, 24]

    @Published var folder = FileManager.default.homeDirectoryForCurrentUser
    @Published var minSize: Int64 = 100_000_000
    @Published var unusedMonths = 0
    @Published var files: [FoundFile] = []
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var itemsSeen = 0
    @Published var failures: [Trash.Failure] = []
    /// When the results came from an earlier scan instead of a fresh one.
    @Published var reusedFrom: Date?

    private var flag: CancelFlag?

    init() {
        _ = NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { [weak self] note in
            let urls = Set(note.userInfo?[Trash.movedURLsKey] as? [URL] ?? [])
            Task { @MainActor in self?.files.removeAll { urls.contains($0.url) } }
        }
    }

    func addToBasket(_ ids: Set<URL>) {
        CleanupBasket.shared.add(files.filter { ids.contains($0.url) }.map { ($0.url, $0.size) }, source: "Large & Old Files")
    }

    var visible: [FoundFile] {
        let cutoff = unusedMonths == 0 ? nil : Calendar.current.date(byAdding: .month, value: -unusedMonths, to: Date())
        return files.filter { file in
            file.size >= minSize && (cutoff == nil || file.lastUsed < cutoff!)
        }
    }

    /// Searches `folder`. Unless `fresh` is set, a recent scan from any screen is reused.
    func scan(fresh: Bool = false) {
        flag?.cancel()
        let flag = CancelFlag()
        self.flag = flag
        isScanning = true
        itemsSeen = 0
        failures = []
        let folder = self.folder
        let smallest = Self.sizeOptions.min() ?? 0
        let box = WeakBox(self)
        let report: @Sendable (Int) -> Void = { n in
            Task { @MainActor in box.value?.itemsSeen = n }
        }
        Task {
            guard let result = await IndexedFiles.files(in: folder, minSize: smallest, fresh: fresh,
                                                        cancel: flag, progress: report),
                  !flag.isCancelled else { return }
            self.files = FileCollector.droppingHardLinks(result.files).sorted { $0.size > $1.size }
            self.reusedFrom = result.reusedFrom
            self.isScanning = false
            self.hasScanned = true
        }
    }

    func stop() {
        flag?.cancel()
        isScanning = false
    }

    /// Removes the local copies of iCloud Drive files; they stay in iCloud and leave this list.
    func removeDownloads(_ ids: Set<URL>) {
        let result = ICloudFiles.removeDownloads(Array(ids))
        let removed = Set(result.removed)
        files.removeAll { removed.contains($0.url) }
        failures = result.failed
    }

    func trash(_ ids: Set<URL>) {
        let sizes = Dictionary(files.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
        let result = Trash.move(Array(ids), sizes: sizes, reason: "Large & Old Files")
        let moved = Set(result.moved)
        files.removeAll { moved.contains($0.url) }
        failures = result.failed
    }
}

struct LargeFilesView: View {
    @ObservedObject var model: LargeFilesViewModel
    @State private var selection = Set<URL>()
    @State private var sortOrder = [KeyPathComparator(\FoundFile.size, order: .reverse)]
    @State private var confirm = false
    @State private var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            FolderScanHeader(folder: model.folder, isScanning: model.isScanning, reusedFrom: model.reusedFrom,
                             onChange: { model.folder = $0; model.scan() },
                             onScan: { model.scan(fresh: true) }, onStop: { model.stop() })
            filters
            Divider()
            if model.isScanning {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.large).tint(SidebarSection.large.color)
                    Text("Looking through \(model.itemsSeen.formatted()) items…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.hasScanned {
                placeholder
            } else {
                table
            }
            Divider()
            bottomBar
        }
        .navigationTitle("Large & Old Files")
        .quickLookPreview($preview)
        .background { QuickLookShortcut(preview: $preview, selected: selection.first) }
        .confirmationDialog(confirmTitle, isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) {
                model.trash(selection)
                selection = []
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can put items back from the Trash until you empty it.")
        }
    }

    private var rows: [FoundFile] { model.visible.sorted(using: sortOrder) }

    private var selectedSize: Int64 {
        model.files.filter { selection.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    private var confirmTitle: String {
        String(localized: "Move \(selection.count) file(s) (\(formatBytes(selectedSize))) to the Trash?")
    }

    private var filters: some View {
        HStack(spacing: 16) {
            Picker("Bigger than", selection: $model.minSize) {
                ForEach(LargeFilesViewModel.sizeOptions, id: \.self) { Text(formatBytes($0)).tag($0) }
            }
            .frame(width: 200)
            Picker("Not used for", selection: $model.unusedMonths) {
                ForEach(LargeFilesViewModel.ageOptions, id: \.self) { months in
                    Text(ageLabel(months)).tag(months)
                }
            }
            .frame(width: 220)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func ageLabel(_ months: Int) -> String {
        switch months {
        case 0: return String(localized: "Any time")
        case 1: return String(localized: "1 month")
        case 12: return String(localized: "1 year")
        case let m where m % 12 == 0: return String(localized: "\(m / 12) years")
        default: return String(localized: "\(months) months")
        }
    }

    private var placeholder: some View {
        EmptyState(section: .large, title: "Find big files you no longer use",
                   message: "Old downloads, disk images, videos and archives are usually the easiest space to win back.") {
            Button("Scan Home Folder") { model.scan() }.buttonStyle(.gradient(.large))
        }
    }

    /// Warmer colors for bigger files.
    private func sizeColor(_ size: Int64) -> Color {
        switch size {
        case 5_000_000_000...: return Color(hex: 0xE5383B)
        case 1_000_000_000...: return Color(hex: 0xF2602E)
        case 500_000_000...: return Color(hex: 0xF2A22E)
        default: return .primary
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { file in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                        .resizable().frame(width: 16, height: 16)
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                }
            }
            TableColumn("Size", value: \.size) { file in
                Text(formatBytes(file.size)).monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(sizeColor(file.size))
            }
            .width(min: 70, ideal: 80, max: 100)
            TableColumn("Last used", value: \.lastUsed) { file in
                Text(file.lastUsed == .distantPast ? String(localized: "Unknown")
                     : file.lastUsed.formatted(date: .abbreviated, time: .omitted))
            }
            .width(min: 90, ideal: 110, max: 140)
            TableColumn("Folder", value: \.folder) { file in
                Text(file.folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
        }
        .contextMenu(forSelectionType: URL.self) { ids in
            Button("Open") { ids.forEach { NSWorkspace.shared.open($0) } }
            Button("Quick Look") { preview = ids.first }.disabled(ids.isEmpty)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(ids)) }
            if !ids.isEmpty && ids.allSatisfy({ ICloudFiles.canRemoveDownload($0) }) {
                Button("Remove Download (Keep in iCloud)") { model.removeDownloads(ids) }
            }
            Divider()
            Button("Add to Basket") { model.addToBasket(ids) }.disabled(ids.isEmpty)
            Button("Move to Trash…") { selection = ids; confirm = true }
        } primaryAction: { ids in
            NSWorkspace.shared.activateFileViewerSelecting(Array(ids))
        }
        .onDeleteCommand { if !selection.isEmpty { confirm = true } }
    }

    private var bottomBar: some View {
        HStack {
            if let failure = model.failures.first {
                Label("Couldn't move \(failure.url.lastPathComponent): \(failure.message)",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(1)
            } else if selection.isEmpty {
                let total = model.visible.reduce(0) { $0 + $1.size }
                Text("\(model.visible.count) files, \(formatBytes(total))").foregroundStyle(.secondary)
            } else {
                Text("\(selection.count) selected, \(formatBytes(selectedSize))")
            }
            Spacer()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(selection)) }
                .disabled(selection.isEmpty)
            AddToBasketButton(count: selection.count) { model.addToBasket(selection) }
            Button("Move to Trash…", role: .destructive) { confirm = true }
                .buttonStyle(.trash)
                .disabled(selection.isEmpty)
        }
        .padding(10)
    }
}
