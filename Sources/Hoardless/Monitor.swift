import SwiftUI
import AppKit
import UserNotifications
import ServiceManagement

/// Preference keys, shared by the Settings window and the background monitor.
enum Prefs {
    static let showMenuBar = "showMenuBar"
    static let lowSpaceWarning = "lowSpaceWarning"
    static let lowSpaceGB = "lowSpaceGB"
    static let weeklyReminder = "weeklyReminder"
    static let lastLowSpaceAlert = "lastLowSpaceAlert"
    static let lastWeeklyCheck = "lastWeeklyCheck"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            showMenuBar: true,
            lowSpaceWarning: true,
            lowSpaceGB: 20,
            weeklyReminder: true,
        ])
    }
}

/// Watches free space for the menu bar item, warns when the disk gets full,
/// and once a week checks how much junk has built up.
@MainActor
final class DiskMonitor: ObservableObject {
    static let shared = DiskMonitor()

    @Published private(set) var total: Int64 = 0
    @Published private(set) var available: Int64 = 0
    @Published private(set) var junkEstimate: Int64?
    @Published private(set) var isEstimating = false

    private var timer: Timer?
    private let defaults = UserDefaults.standard

    /// Notifications only work from a real .app bundle (not `swift run`).
    private var canNotify: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    var usedFraction: Double { total > 0 ? Double(total - available) / Double(total) : 0 }

    private init() {}

    func start() {
        Prefs.registerDefaults()
        refresh()
        if canNotify {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in DiskMonitor.shared.tick() }
        }
        NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { _ in
            Task { @MainActor in DiskMonitor.shared.refresh() }
        }
        tick()
    }

    func refresh() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            total = Int64(values.volumeTotalCapacity ?? 0)
            available = values.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }

    private func tick() {
        refresh()
        checkLowSpace()
        checkWeekly()
    }

    private func checkLowSpace() {
        guard defaults.bool(forKey: Prefs.lowSpaceWarning), total > 0 else { return }
        let limit = Int64(defaults.integer(forKey: Prefs.lowSpaceGB)) * 1_000_000_000
        guard available < limit else { return }
        // At most one warning a day.
        let last = defaults.object(forKey: Prefs.lastLowSpaceAlert) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        defaults.set(Date(), forKey: Prefs.lastLowSpaceAlert)
        notify(title: String(localized: "Your disk is almost full"),
               body: String(localized: "Only \(formatBytes(available)) left. Open Hoardless to free up space."))
    }

    private func checkWeekly() {
        guard defaults.bool(forKey: Prefs.weeklyReminder) else { return }
        let last = defaults.object(forKey: Prefs.lastWeeklyCheck) as? Date
        if last == nil {
            // First run: start counting the week from now.
            defaults.set(Date(), forKey: Prefs.lastWeeklyCheck)
            return
        }
        guard Date().timeIntervalSince(last!) > 7 * 86_400 else { return }
        defaults.set(Date(), forKey: Prefs.lastWeeklyCheck)
        estimateJunk { size in
            guard size > 500_000_000 else { return }
            self.notify(title: String(localized: "Weekly check: \(formatBytes(size)) of junk"),
                        body: String(localized: "Caches, logs and build data have piled up. Open Junk Cleaner to review and clean them."))
        }
    }

    /// Adds up the categories Junk Cleaner selects by default.
    func estimateJunk(then done: ((Int64) -> Void)? = nil) {
        guard !isEstimating else { return }
        isEstimating = true
        Task {
            let size = await Task.detached(priority: .utility) { () -> Int64 in
                JunkCategory.all.filter(\.recommended)
                    .flatMap { $0.findItems() }
                    .reduce(0) { $0 + $1.size }
            }.value
            self.junkEstimate = size
            self.isEstimating = false
            done?(size)
        }
    }

    private func notify(title: String, body: String) {
        guard canNotify else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: Launch at login

    var launchesAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            objectWillChange.send()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// The small window that opens from the menu bar item.
struct MenuBarContent: View {
    @ObservedObject var monitor = DiskMonitor.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Hoardless").font(.headline)
                    Text("Macintosh HD").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int((monitor.usedFraction * 100).rounded()))% used").font(.caption.weight(.bold))
            }
            SizeBar(fraction: monitor.usedFraction, colors: usageColors)
            HStack {
                Text("\(formatBytes(monitor.available)) free").font(.title3.weight(.semibold))
                Spacer()
                Text("of \(formatBytes(monitor.total))").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Image(systemName: "sparkles").foregroundStyle(SidebarSection.junk.gradient)
                if monitor.isEstimating {
                    Text("Checking for junk…")
                    Spacer()
                    ProgressView().controlSize(.small)
                } else if let junk = monitor.junkEstimate {
                    Text("About \(formatBytes(junk)) of junk")
                    Spacer()
                } else {
                    Text("How much junk is there?")
                    Spacer()
                }
                Button("Check") { monitor.estimateJunk() }.disabled(monitor.isEstimating)
            }
            Divider()
            HStack {
                Button("Open Hoardless") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(GradientButtonStyle(gradient: Theme.brand, compact: true))
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { monitor.refresh() }
    }

    private var usageColors: [Color] {
        if monitor.usedFraction > 0.9 { return [Color(hex: 0xFF8A65), Color(hex: 0xE5383B)] }
        if monitor.usedFraction > 0.75 { return [Color(hex: 0xFFE27A), Color(hex: 0xF27A2E)] }
        return [Theme.mint, Theme.teal]
    }
}

/// Text shown in the menu bar: free space, e.g. "120 GB".
struct MenuBarLabel: View {
    @ObservedObject var monitor = DiskMonitor.shared

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: monitor.usedFraction > 0.9 ? "externaldrive.fill.badge.exclamationmark" : "internaldrive")
            Text(ByteCountFormatter.string(fromByteCount: monitor.available, countStyle: .file))
        }
    }
}

struct SettingsView: View {
    @AppStorage(Prefs.showMenuBar) private var showMenuBar = true
    @AppStorage(Prefs.lowSpaceWarning) private var lowSpaceWarning = true
    @AppStorage(Prefs.lowSpaceGB) private var lowSpaceGB = 20
    @AppStorage(Prefs.weeklyReminder) private var weeklyReminder = true
    @ObservedObject private var monitor = DiskMonitor.shared
    @State private var loginError: String?
    @ObservedObject private var access = FullDiskAccess.shared

    var body: some View {
        Form {
            Section("Privacy") {
                LabeledContent("Full Disk Access") {
                    if access.isGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Settings") { FullDiskAccess.openSettings() }
                    }
                }
                if !access.isGranted {
                    FullDiskAccessSteps().font(.caption)
                }
            }
            Section("Menu bar") {
                Toggle("Show free space in the menu bar", isOn: $showMenuBar)
                Toggle("Open Hoardless at login", isOn: Binding(
                    get: { monitor.launchesAtLogin },
                    set: { loginError = monitor.setLaunchAtLogin($0) }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.orange)
                }
            }
            ExclusionsSettings()
            UpdateSettings()
            Section("Reminders") {
                Toggle("Warn me when free space drops low", isOn: $lowSpaceWarning)
                Stepper("Warn below \(lowSpaceGB) GB", value: $lowSpaceGB, in: 5...500, step: 5)
                    .disabled(!lowSpaceWarning)
                Toggle("Weekly junk check", isOn: $weeklyReminder)
                Text("Once a week Hoardless adds up caches, logs and build data, and lets you know if there's more than 500 MB to clean. Reminders work while Hoardless is open or in the menu bar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical, 8)
    }
}
