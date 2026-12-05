import SwiftUI
import AppKit

/// One item Hoardless moved to the Trash.
struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    let original: URL
    /// Where the item ended up in the Trash (nil if macOS didn't say).
    let trashed: URL?
    let size: Int64
    var reason: String = ""
    var date = Date()
    var restored = false

    var name: String { original.lastPathComponent }
    var folder: String { original.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }

    /// The item can be put back while it is still in the Trash and nothing has taken its old place.
    var canRestore: Bool {
        guard !restored, let trashed else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: trashed.path) && !fm.fileExists(atPath: original.path)
    }

    var stillInTrash: Bool {
        guard let trashed else { return false }
        return FileManager.default.fileExists(atPath: trashed.path)
    }
}

/// Keeps the list of everything Hoardless removed, saved in ~/Library/Application Support/Hoardless.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var entries: [HistoryEntry] = []
    @Published var message: String?

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hoardless", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("history.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = saved
        }
    }

    func add(_ new: [HistoryEntry]) {
        guard !new.isEmpty else { return }
        entries.insert(contentsOf: new, at: 0)
        save()
    }

    /// Moves an item from the Trash back to where it was.
    func restore(_ entry: HistoryEntry) {
        guard let index = entries.firstIndex(of: entry), let trashed = entry.trashed else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: entry.original.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: trashed, to: entry.original)
            entries[index].restored = true
            message = String(localized: "Put back \(entry.name) in \(entry.folder).")
            save()
            NotificationCenter.default.post(name: .hoardlessDidTrash, object: nil)
        } catch {
            message = String(localized: "Couldn't put back \(entry.name): \(error.localizedDescription)")
        }
    }

    /// Forgets the list. Nothing is restored or deleted.
    func clear() {
        entries = []
        save()
    }

    var freedTotal: Int64 { entries.filter { !$0.restored }.reduce(0) { $0 + $1.size } }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

struct HistoryView: View {
    @ObservedObject var store = HistoryStore.shared
    @State private var confirmClear = false
    /// Redraws restore buttons when the Trash may have changed.
    @State private var tick = 0

    private struct Day: Identifiable {
        let day: Date
        let entries: [HistoryEntry]
        var id: Date { day }
    }

    private var days: [Day] {
        let grouped = Dictionary(grouping: store.entries) { Calendar.current.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { Day(day: $0, entries: grouped[$0]!.sorted { $0.date > $1.date }) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.entries.isEmpty {
                EmptyState(section: .history, title: "Nothing cleaned yet",
                           message: "Everything Hoardless moves to the Trash shows up here, so you can put it back in one click.") {
                    EmptyView()
                }
            } else {
                List {
                    ForEach(days) { group in
                        Section {
                            ForEach(group.entries) { entry in row(entry) }
                        } header: {
                            HStack {
                                Text(group.day.formatted(date: .complete, time: .omitted)).font(.headline)
                                Spacer()
                                Pill(text: formatBytes(group.entries.filter { !$0.restored }.reduce(0) { $0 + $1.size }),
                                     color: SidebarSection.history.color)
                            }
                        }
                    }
                }
                .id(tick)
                Divider()
                HStack {
                    if let message = store.message {
                        Label(message, systemImage: "arrow.uturn.backward.circle.fill")
                            .foregroundStyle(SidebarSection.history.color).lineLimit(1)
                    } else {
                        Text("\(store.entries.count) items, ") + Text(formatBytes(store.freedTotal)).bold()
                            + Text(" moved to the Trash")
                    }
                    Spacer()
                    Button("Open Trash") {
                        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                    }
                    Button("Clear History…") { confirmClear = true }
                }
                .padding(10)
            }
        }
        .navigationTitle("Cleanup History")
        .onAppear { tick += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .hoardlessDidTrash)) { _ in tick += 1 }
        .confirmationDialog("Clear the cleanup history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { store.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only the list is cleared. Items stay in the Trash until you empty it.")
        }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: (entry.stillInTrash ? entry.trashed! : entry.original).path))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .strikethrough(!entry.restored && !entry.stillInTrash, color: .secondary)
                    .lineLimit(1).truncationMode(.middle)
                Text([entry.folder, String(localized: String.LocalizationValue(entry.reason))].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(entry.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            Text(entry.size > 0 ? formatBytes(entry.size) : "").monospacedDigit().frame(width: 70, alignment: .trailing)
            if entry.restored {
                Label("Put back", systemImage: "checkmark").font(.caption).foregroundStyle(.green).frame(width: 90)
            } else if entry.canRestore {
                Button("Put Back") { store.restore(entry) }
                    .buttonStyle(.gradient(.history, compact: true))
                    .frame(width: 90)
            } else {
                Text(entry.stillInTrash ? LocalizedStringKey("Spot taken") : LocalizedStringKey("Trash emptied"))
                    .font(.caption).foregroundStyle(.secondary).frame(width: 90)
            }
        }
        .contextMenu {
            if entry.stillInTrash, let trashed = entry.trashed {
                Button("Show in Trash") { NSWorkspace.shared.activateFileViewerSelecting([trashed]) }
            }
        }
    }
}
