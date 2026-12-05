import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
    case overview = "Storage Overview"
    case explorer = "Disk Explorer"
    case large = "Large & Old Files"
    case duplicates = "Duplicates"
    case photos = "Similar Photos"
    case junk = "Junk Cleaner"
    case uninstaller = "App Uninstaller"
    case startup = "Login Items"
    case basket = "Cleanup Basket"
    case history = "Cleanup History"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "chart.pie.fill"
        case .explorer: return "internaldrive"
        case .large: return "doc.badge.clock"
        case .duplicates: return "doc.on.doc"
        case .photos: return "photo.stack"
        case .junk: return "sparkles"
        case .uninstaller: return "trash.square"
        case .startup: return "power"
        case .basket: return "basket.fill"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

struct ContentView: View {
    @State private var section: SidebarSection? = .explorer
    @StateObject private var explorer = ExplorerViewModel()
    @StateObject private var junk = JunkViewModel()
    @StateObject private var large = LargeFilesViewModel()
    @StateObject private var duplicates = DuplicatesViewModel()
    @StateObject private var photos = SimilarPhotosViewModel()
    @StateObject private var loginItems = LoginItemsViewModel()
    @StateObject private var uninstaller = UninstallerViewModel()
    @StateObject private var overview = StorageOverviewModel()
    @ObservedObject private var basket = CleanupBasket.shared

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(SidebarSection.allCases, selection: $section) { item in
                    HStack(spacing: 10) {
                        SectionIcon(section: item)
                        Text(LocalizedStringKey(item.rawValue))
                    }
                    .padding(.vertical, 3)
                    .badge(item == .basket ? basket.items.count : 0)
                    .tag(item)
                }
                VolumeUsageView()
                    .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            let current = section ?? .explorer
            VStack(spacing: 0) {
                UpdateBanner()
                FullDiskAccessBanner()
                ScreenHeader(section: current)
                Divider()
                Group {
                    switch current {
                    case .overview: StorageOverviewView(model: overview)
                    case .explorer: ExplorerView(model: explorer)
                    case .large: LargeFilesView(model: large)
                    case .duplicates: DuplicatesView(model: duplicates)
                    case .photos: SimilarPhotosView(model: photos)
                    case .junk: JunkCleanerView(model: junk)
                    case .uninstaller: UninstallerView(model: uninstaller)
                    case .startup: LoginItemsView(model: loginItems)
                    case .basket: CleanupBasketView()
                    case .history: HistoryView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .tint(current.color)
        }
    }
}

/// Small "disk usage" gauge for the startup volume.
struct VolumeUsageView: View {
    @State private var total: Int64 = 0
    @State private var available: Int64 = 0

    var body: some View {
        let used = total > 0 ? Double(total - available) / Double(total) : 0
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "internaldrive.fill")
                Text("Macintosh HD").font(.caption.weight(.semibold))
                Spacer()
                if total > 0 { Text("\(Int((used * 100).rounded()))%").font(.caption.weight(.bold)).monospacedDigit() }
            }
            .foregroundStyle(.white)
            if total > 0 {
                SizeBar(fraction: used, colors: usageColors(used))
                Text("\(formatBytes(available)) free of \(formatBytes(total))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.night))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .hoardlessDidTrash)) { _ in refresh() }
    }

    /// Mint while there is room, orange then red as the disk fills up.
    private func usageColors(_ used: Double) -> [Color] {
        if used > 0.9 { return [Color(hex: 0xFF8A65), Color(hex: 0xE5383B)] }
        if used > 0.75 { return [Color(hex: 0xFFE27A), Color(hex: 0xF27A2E)] }
        return [Theme.mint, Theme.teal]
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
