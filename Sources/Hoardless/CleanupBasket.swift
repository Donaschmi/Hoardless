import SwiftUI
import AppKit

/// Collects items from every screen so they can be reviewed and moved to the Trash in one go.
/// Kept for this session only.
@MainActor
final class CleanupBasket: ObservableObject {
    static let shared = CleanupBasket()

    struct Item: Identifiable, Hashable {
        let url: URL
        let size: Int64
        /// The screen it was added from.
        let source: String
        var id: URL { url }
        var name: String { url.lastPathComponent }
        var folder: String { url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var lastResult: String?
    @Published private(set) var failures: [Trash.Failure] = []

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    private init() {
        _ = NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { note in
            let urls = note.userInfo?[Trash.movedURLsKey] as? [URL] ?? []
            Task { @MainActor in CleanupBasket.shared.forget(urls) }
        }
    }

    func contains(_ url: URL) -> Bool { items.contains { $0.url == url } }

    /// Adds items, skipping ones already in the basket and anything inside or around them,
    /// so the same space isn't counted twice.
    func add(_ new: [(url: URL, size: Int64)], source: String) {
        lastResult = nil
        for entry in new {
            let path = entry.url.standardizedFileURL.path
            let overlaps = items.contains { item in
                let other = item.url.standardizedFileURL.path
                return other == path || path.hasPrefix(other + "/")
            }
            if overlaps { continue }
            // A folder replaces items already added from inside it.
            items.removeAll { $0.url.standardizedFileURL.path.hasPrefix(path + "/") }
            items.append(Item(url: entry.url, size: entry.size, source: source))
        }
    }

    func remove(_ ids: Set<URL>) {
        items.removeAll { ids.contains($0.url) }
    }

    func clear() {
        items = []
    }

    /// Moves everything in the basket to the Trash.
    func trashAll() {
        let sizes = Dictionary(items.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
        let result = Trash.move(items.map(\.url), sizes: sizes, reason: "Cleanup Basket")
        let freed = result.moved.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
        forget(result.moved)
        failures = result.failed
        lastResult = String(localized: "Moved \(formatBytes(freed)) to the Trash. Empty the Trash to free the space.")
    }

    private func forget(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let moved = Set(urls)
        items.removeAll { moved.contains($0.url) }
    }
}

/// "Add to Basket" button used in the screens' bottom bars.
struct AddToBasketButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Add to Basket", systemImage: "basket")
        }
        .disabled(count == 0)
        .help("Collect items from different screens, then review and move them to the Trash together.")
    }
}

struct CleanupBasketView: View {
    @ObservedObject var basket = CleanupBasket.shared
    @State private var selection = Set<URL>()
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            if basket.items.isEmpty {
                EmptyState(section: .basket, title: "Your basket is empty",
                           message: "Use Add to Basket in Disk Explorer, Large & Old Files, Duplicates or Similar Photos to collect items, then review them here and move them to the Trash together.") {
                    if let result = basket.lastResult {
                        Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            } else {
                Table(basket.items, selection: $selection) {
                    TableColumn("Name") { item in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                .resizable().frame(width: 16, height: 16)
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    TableColumn("Size") { item in
                        Text(formatBytes(item.size)).monospacedDigit()
                    }
                    .width(min: 70, ideal: 80, max: 100)
                    TableColumn("From") { item in
                        Text(LocalizedStringKey(item.source)).foregroundStyle(.secondary)
                    }
                    .width(min: 90, ideal: 130, max: 180)
                    TableColumn("Folder") { item in
                        Text(item.folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                .contextMenu(forSelectionType: URL.self) { ids in
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(ids)) }
                    Button("Remove from Basket") { basket.remove(ids) }
                }
                .onDeleteCommand { basket.remove(selection); selection = [] }
            }
            if !basket.failures.isEmpty {
                Divider()
                Label("\(basket.failures.count) item(s) could not be moved: \(basket.failures[0].message)",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(1)
                    .padding(8)
            }
            Divider()
            HStack {
                Text("\(basket.items.count) items, \(formatBytes(basket.totalSize))").foregroundStyle(.secondary)
                Spacer()
                Button("Remove from Basket") { basket.remove(selection); selection = [] }
                    .disabled(selection.isEmpty)
                Button("Empty Basket") { basket.clear() }
                    .disabled(basket.items.isEmpty)
                Button("Move All to Trash…", role: .destructive) { confirm = true }
                    .buttonStyle(.trash)
                    .disabled(basket.items.isEmpty)
            }
            .padding(10)
        }
        .navigationTitle("Cleanup Basket")
        .confirmationDialog("Move \(basket.items.count) items (\(formatBytes(basket.totalSize))) to the Trash?",
                            isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) { basket.trashAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can put items back from the Trash or from Cleanup History.")
        }
    }
}
