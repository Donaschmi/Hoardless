import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
    case explorer = "Disk Explorer"
    case large = "Large & Old Files"
    case duplicates = "Duplicates"
    case junk = "Junk Cleaner"
    case uninstaller = "App Uninstaller"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .explorer: return "internaldrive"
        case .large: return "doc.badge.clock"
        case .duplicates: return "doc.on.doc"
        case .junk: return "sparkles"
        case .uninstaller: return "trash.square"
        }
    }
}

struct ContentView: View {
    @State private var section: SidebarSection? = .explorer
    @StateObject private var explorer = ExplorerViewModel()
    @StateObject private var junk = JunkViewModel()
    @StateObject private var large = LargeFilesViewModel()
    @StateObject private var duplicates = DuplicatesViewModel()
    @StateObject private var uninstaller = UninstallerViewModel()

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(SidebarSection.allCases, selection: $section) { item in
                    Label(item.rawValue, systemImage: item.icon).tag(item)
                }
                VolumeUsageView()
                    .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            switch section ?? .explorer {
            case .explorer: ExplorerView(model: explorer)
            case .large: LargeFilesView(model: large)
            case .duplicates: DuplicatesView(model: duplicates)
            case .junk: JunkCleanerView(model: junk)
            case .uninstaller: UninstallerView(model: uninstaller)
            }
        }
    }
}

/// Small "disk usage" gauge for the startup volume.
struct VolumeUsageView: View {
    @State private var total: Int64 = 0
    @State private var available: Int64 = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Macintosh HD").font(.caption).foregroundStyle(.secondary)
            if total > 0 {
                ProgressView(value: Double(total - available), total: Double(total))
                Text("\(formatBytes(available)) free of \(formatBytes(total))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .hoardlessDidTrash)) { _ in refresh() }
    }

    private func refresh() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            total = Int64(values.volumeTotalCapacity ?? 0)
            available = values.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }
}

extension Notification.Name {
    static let hoardlessDidTrash = Notification.Name("hoardlessDidTrash")
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
