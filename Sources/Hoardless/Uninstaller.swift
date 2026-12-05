import SwiftUI
import AppKit

struct InstalledApp: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let bundleID: String?
    let version: String?
    var size: Int64 = 0

    var id: URL { url }
    var isApple: Bool { bundleID?.hasPrefix("com.apple.") ?? false }
    var isSelf: Bool { bundleID != nil && bundleID == Bundle.main.bundleIdentifier }
}

struct Leftover: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int64
    var id: URL { url }
    var displayPath: String { url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}

enum AppFinder {
    static func installedApps() -> [InstalledApp] {
        let fm = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var apps: [InstalledApp] = []
        for root in roots {
            let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for entry in entries {
                if entry.pathExtension == "app" {
                    if let app = makeApp(entry) { apps.append(app) }
                } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    // Apps grouped in a folder, e.g. /Applications/Microsoft Office/…
                    let inner = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
                    for app in inner where app.pathExtension == "app" {
                        if let made = makeApp(app) { apps.append(made) }
                    }
                }
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func makeApp(_ url: URL) -> InstalledApp? {
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApp(url: url, name: name, bundleID: bundle?.bundleIdentifier,
                            version: info["CFBundleShortVersionString"] as? String)
    }

    /// Files an app leaves in ~/Library: settings, caches, containers, saved state and so on.
    static func leftovers(for app: InstalledApp) -> [Leftover] {
        guard let bundleID = app.bundleID, !bundleID.isEmpty else { return [] }
        let lib = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let appName = app.url.deletingPathExtension().lastPathComponent
        // Matching by name only where apps commonly use it, and only for names long enough to be specific.
        let nameUsable = appName.count >= 4

        struct Rule { let folder: String; let byName: Bool; let byContains: Bool }
        let rules: [Rule] = [
            Rule(folder: "Application Support", byName: nameUsable, byContains: false),
            Rule(folder: "Caches", byName: nameUsable, byContains: false),
            Rule(folder: "Logs", byName: nameUsable, byContains: false),
            Rule(folder: "Preferences", byName: false, byContains: false),
            Rule(folder: "Preferences/ByHost", byName: false, byContains: false),
            Rule(folder: "Containers", byName: false, byContains: false),
            Rule(folder: "Group Containers", byName: false, byContains: true),
            Rule(folder: "Saved Application State", byName: false, byContains: false),
            Rule(folder: "HTTPStorages", byName: false, byContains: false),
            Rule(folder: "WebKit", byName: false, byContains: false),
            Rule(folder: "Cookies", byName: false, byContains: false),
            Rule(folder: "Application Scripts", byName: false, byContains: false),
            Rule(folder: "LaunchAgents", byName: false, byContains: true),
        ]

        var found: [Leftover] = []
        for rule in rules {
            let folder = lib.appendingPathComponent(rule.folder)
            let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for entry in entries {
                let name = entry.lastPathComponent
                let matches = name == bundleID
                    || name.hasPrefix(bundleID + ".")
                    || (rule.byName && name == appName)
                    || (rule.byContains && name.contains(bundleID))
                if matches && !Trash.isProtected(entry) {
                    found.append(Leftover(url: entry, size: allocatedSize(of: entry)))
                }
            }
        }
        return found.sorted { $0.size > $1.size }
    }
}

@MainActor
final class UninstallerViewModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var selectedApp: InstalledApp.ID?
    @Published var leftovers: [Leftover] = []
    @Published var chosenLeftovers = Set<URL>()
    @Published var isLoading = false
    @Published var isFindingLeftovers = false
    @Published var search = ""
    @Published var message: String?

    var current: InstalledApp? { apps.first { $0.url == selectedApp } }

    var filteredApps: [InstalledApp] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    func load() {
        guard !isLoading else { return }
        isLoading = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { AppFinder.installedApps() }.value
            self.apps = found
            self.isLoading = false
            // Fill in sizes afterwards so the list shows up right away.
            let sized = await Task.detached(priority: .utility) { () -> [URL: Int64] in
                var sizes: [URL: Int64] = [:]
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: found.count) { i in
                    let size = allocatedSize(of: found[i].url)
                    lock.lock(); sizes[found[i].url] = size; lock.unlock()
                }
                return sizes
            }.value
            for i in self.apps.indices { self.apps[i].size = sized[self.apps[i].url] ?? 0 }
        }
    }

    func select(_ id: InstalledApp.ID?) {
        selectedApp = id
        leftovers = []
        chosenLeftovers = []
        message = nil
        guard let app = current else { return }
        isFindingLeftovers = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { AppFinder.leftovers(for: app) }.value
            guard self.selectedApp == app.id else { return }
            self.leftovers = found
            self.chosenLeftovers = Set(found.map(\.url))
            self.isFindingLeftovers = false
        }
    }

    func runningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        guard let id = app.bundleID else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
    }

    func quit(_ app: InstalledApp) {
        runningInstances(of: app).forEach { $0.terminate() }
        // Give the app a moment to quit, then redraw so the Uninstall button unlocks.
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.objectWillChange.send()
        }
    }

    func uninstall(_ app: InstalledApp) {
        let extras = leftovers.filter { chosenLeftovers.contains($0.url) }
        Task {
            var appTrashed = false
            var problems: [String] = []
            // NSWorkspace asks for an admin password if the app belongs to the system (installed by a .pkg).
            do {
                let trashed = try await NSWorkspace.shared.recycle([app.url])
                appTrashed = true
                HistoryStore.shared.add([HistoryEntry(original: app.url, trashed: trashed[app.url],
                                                      size: app.size, reason: "App Uninstaller")])
            } catch {
                problems.append("\(app.name): \(error.localizedDescription)")
            }
            let result = Trash.move(extras.map(\.url),
                                    sizes: Dictionary(extras.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a }),
                                    reason: "App Uninstaller · \(app.name)")
            problems += result.failed.map { "\($0.url.lastPathComponent): \($0.message)" }
            let freed = (appTrashed ? app.size : 0)
                + extras.filter { result.moved.contains($0.url) }.reduce(0) { $0 + $1.size }

            if appTrashed {
                self.apps.removeAll { $0.url == app.url }
                self.selectedApp = nil
                self.leftovers = []
                NotificationCenter.default.post(name: .hoardlessDidTrash, object: nil)
            } else {
                self.leftovers.removeAll { result.moved.contains($0.url) }
            }
            self.message = problems.isEmpty
                ? String(localized: "Moved \(app.name) and \(result.moved.count) leftover items (\(formatBytes(freed))) to the Trash.")
                : String(localized: "Some items could not be moved.") + " " + problems.prefix(3).joined(separator: " · ")
        }
    }
}

struct UninstallerView: View {
    @ObservedObject var model: UninstallerViewModel
    @State private var confirm = false

    var body: some View {
        // A plain HStack instead of HSplitView: inside NavigationSplitView, HSplitView claims its
        // minimum width from the window and squeezes the sidebar to the left.
        HStack(spacing: 0) {
            appList.frame(width: 280)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("App Uninstaller")
        .toolbar {
            Button { model.load() } label: { Label("Reload", systemImage: "arrow.clockwise") }
        }
        .onAppear { if model.apps.isEmpty { model.load() } }
    }

    private var appList: some View {
        VStack(spacing: 0) {
            TextField("Search apps", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .padding(8)
            List(selection: Binding(get: { model.selectedApp }, set: { model.select($0) })) {
                ForEach(model.filteredApps) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                            .resizable().frame(width: 24, height: 24)
                        Text(app.name).lineLimit(1)
                        Spacer()
                        Text(app.size > 0 ? formatBytes(app.size) : "")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .tag(app.url)
                }
            }
            .overlay { if model.isLoading { ProgressView() } }
        }
    }

    @ViewBuilder private var detail: some View {
        if let app = model.current {
            appDetail(app)
        } else {
            EmptyState(section: .uninstaller, title: "Pick an app",
                       message: model.message.map { LocalizedStringKey($0) } ?? "Hoardless removes it together with the settings, caches and other files it leaves behind.") {
                EmptyView()
            }
        }
    }

    private func appDetail(_ app: InstalledApp) -> some View {
        let running = !model.runningInstances(of: app).isEmpty
        let blocked = app.isApple || app.isSelf
        let extrasSize = model.leftovers.filter { model.chosenLeftovers.contains($0.url) }.reduce(0) { $0 + $1.size }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable().frame(width: 64, height: 64)
                    .shadow(color: SidebarSection.uninstaller.color.opacity(0.35), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title2).bold()
                    Text([app.version.map { String(localized: "Version \($0)") }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    Text("App: \(formatBytes(app.size))").font(.caption)
                }
            }
            if blocked {
                Label(app.isApple ? LocalizedStringKey("Apple apps are part of macOS and can't be removed here.")
                                  : LocalizedStringKey("Hoardless can't remove itself."),
                      systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            }
            Text("Leftover files").font(.headline)
            if model.isFindingLeftovers {
                ProgressView().controlSize(.small)
            } else if model.leftovers.isEmpty {
                Text("None found.").foregroundStyle(.secondary)
            } else {
                List {
                    ForEach(model.leftovers) { item in
                        HStack {
                            Toggle("", isOn: Binding(
                                get: { model.chosenLeftovers.contains(item.url) },
                                set: { on in
                                    if on { model.chosenLeftovers.insert(item.url) } else { model.chosenLeftovers.remove(item.url) }
                                })).labelsHidden()
                            Text(item.displayPath).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(formatBytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                        }
                    }
                }
            }
            if let message = model.message { Text(message).foregroundStyle(.orange) }
            Spacer(minLength: 0)
            HStack {
                if running {
                    Label("\(app.name) is running.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button("Quit \(app.name)") { model.quit(app) }
                }
                Spacer()
                Button("Uninstall (\(formatBytes(app.size + extrasSize)))…", role: .destructive) { confirm = true }
                    .buttonStyle(.trash)
                    .disabled(blocked || running || model.isFindingLeftovers)
            }
        }
        .padding()
        .confirmationDialog("Move \(app.name) and \(model.chosenLeftovers.count) leftover items to the Trash?",
                            isPresented: $confirm) {
            Button("Uninstall", role: .destructive) { model.uninstall(app) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can put everything back from the Trash until you empty it.")
        }
    }
}
