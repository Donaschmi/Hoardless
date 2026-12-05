import SwiftUI
import AppKit

/// Where a junk category finds its items, besides plain folder contents.
enum JunkSource: Hashable {
    /// Files under the given folders (relative to home) with one of the extensions (any when empty),
    /// not changed or opened for `olderThanDays` days and at least `minSize` bytes.
    case files(in: [String], extensions: Set<String>, olderThanDays: Int, minSize: Int64, maxDepth: Int)
    /// Folders with this exact name anywhere under the given folders, e.g. node_modules in your projects.
    case foldersNamed(String, under: [String], maxDepth: Int)
}

/// A known kind of junk: folders whose *contents* are safe to remove (apps recreate them as needed).
struct JunkCategory: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    /// Paths relative to the home folder. For a folder its contents are cleaned and the folder kept;
    /// a file is offered as a whole.
    let folders: [String]
    /// Selected by default after a scan.
    let recommended: Bool
    /// Bundle ID of an app that must be quit before cleaning.
    var requiresQuit: String? = nil
    /// A search instead of (or in addition to) plain folder contents.
    var source: JunkSource? = nil
    /// Child names skipped in `folders` (because another category shows them).
    var excluding: Set<String> = []
    /// Group heading in the list.
    var group: String = "System junk"
    /// The folders are protected by macOS and look empty without Full Disk Access.
    var needsFullDiskAccess = false

    var urls: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return folders.map { home.appendingPathComponent($0) }
    }

    static let all: [JunkCategory] = [
        JunkCategory(id: "caches", title: "App caches",
                     detail: "Temporary files apps keep to load faster. Apps rebuild them. Quit apps first for best results.",
                     icon: "shippingbox", folders: ["Library/Caches"], recommended: true,
                     excluding: ["Homebrew", "pip", "Yarn", "com.apple.dt.Xcode"]),
        JunkCategory(id: "logs", title: "Log files",
                     detail: "Diagnostic logs written by apps.",
                     icon: "doc.text", folders: ["Library/Logs"], recommended: true),
        JunkCategory(id: "xcode-derived", title: "Xcode build data",
                     detail: "DerivedData: intermediate build products. Xcode rebuilds them on the next build.",
                     icon: "hammer", folders: ["Library/Developer/Xcode/DerivedData"], recommended: true,
                     group: "Developer"),
        JunkCategory(id: "xcode-device", title: "Old iOS device support",
                     detail: "Debug symbols for iOS versions of devices you connected. Re-downloaded when you connect that device again.",
                     icon: "iphone", folders: ["Library/Developer/Xcode/iOS DeviceSupport",
                                               "Library/Developer/Xcode/watchOS DeviceSupport"], recommended: false,
                     group: "Developer"),
        JunkCategory(id: "simulator-caches", title: "Simulator caches",
                     detail: "Caches of the iOS Simulator.",
                     icon: "ipad.and.iphone", folders: ["Library/Developer/CoreSimulator/Caches"], recommended: true,
                     group: "Developer"),
        JunkCategory(id: "simulators", title: "iOS Simulator devices",
                     detail: "Each simulated iPhone or iPad with its apps and data. Xcode can create them again; their content is lost.",
                     icon: "iphone.gen3", folders: ["Library/Developer/CoreSimulator/Devices"], recommended: false,
                     requiresQuit: "com.apple.iphonesimulator", excluding: ["device_set.plist"], group: "Developer"),
        JunkCategory(id: "dev-caches", title: "Developer package caches",
                     detail: "Downloaded packages for Homebrew, pip, Yarn, npm, Gradle, CocoaPods and Cargo. Re-downloaded when needed.",
                     icon: "cube.box", folders: ["Library/Caches/Homebrew", "Library/Caches/pip", "Library/Caches/Yarn",
                                                 ".npm/_cacache", ".gradle/caches", ".cocoapods/repos",
                                                 ".cargo/registry/cache", ".cache/pip"],
                     recommended: false, group: "Developer"),
        JunkCategory(id: "node-modules", title: "node_modules folders",
                     detail: "Installed JavaScript packages in your projects. Run npm install (or yarn) to get them back.",
                     icon: "shippingbox.and.arrow.backward", folders: [], recommended: false,
                     source: .foldersNamed("node_modules", under: [""], maxDepth: 7), group: "Developer"),
        JunkCategory(id: "ios-backups", title: "iPhone and iPad backups",
                     detail: "Local backups made by Finder. Delete only backups of devices you no longer have, or that are also in iCloud.",
                     icon: "externaldrive.badge.timemachine", folders: ["Library/Application Support/MobileSync/Backup"],
                     recommended: false, group: "Developer", needsFullDiskAccess: true),
        JunkCategory(id: "docker", title: "Docker Desktop disk image",
                     detail: "Docker.raw holds ALL your Docker images, containers and volumes. Removing it gives you a fresh, empty Docker. Docker Desktop must be quit first.",
                     icon: "shippingbox.circle",
                     folders: ["Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"],
                     recommended: false, requiresQuit: "com.docker.docker", group: "Developer"),
        JunkCategory(id: "installers", title: "Installers and disk images",
                     detail: "Leftover .dmg, .pkg, .xip and .iso files in Downloads and on the Desktop. Once an app is installed, you rarely need these.",
                     icon: "opticaldiscdrive", folders: [], recommended: false,
                     source: .files(in: ["Downloads", "Desktop"], extensions: ["dmg", "pkg", "mpkg", "xip", "iso"],
                                    olderThanDays: 0, minSize: 0, maxDepth: 3),
                     group: "Downloads"),
        JunkCategory(id: "old-downloads", title: "Downloads not used for 3 months",
                     detail: "Files in your Downloads folder you haven't opened or changed in 90 days, biggest first.",
                     icon: "arrow.down.circle", folders: [], recommended: false,
                     source: .files(in: ["Downloads"], extensions: [], olderThanDays: 90, minSize: 0, maxDepth: 4),
                     group: "Downloads"),
        JunkCategory(id: "mail-downloads", title: "Mail attachments you opened",
                     detail: "Copies Mail saves when you open an attachment. The originals stay in your emails.",
                     icon: "envelope", folders: ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
                                                 "Library/Mail Downloads"],
                     recommended: false, group: "Mail & Messages"),
        JunkCategory(id: "messages-attachments", title: "Old Messages attachments",
                     detail: "Photos, videos and files sent in Messages more than a year ago, over 1 MB. They disappear from those conversations.",
                     icon: "message", folders: [], recommended: false,
                     source: .files(in: ["Library/Messages/Attachments"], extensions: [], olderThanDays: 365,
                                    minSize: 1_000_000, maxDepth: 6),
                     group: "Mail & Messages", needsFullDiskAccess: true),
    ]

    static var groups: [String] {
        var seen: [String] = []
        for category in all where !seen.contains(category.group) { seen.append(category.group) }
        return seen
    }

    /// Finds this category's items. Runs on a background thread.
    func findItems() -> [JunkItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list: [JunkItem] = []
        for folder in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: folder.path, isDirectory: &isDir) else { continue }
            let children = isDir.boolValue
                ? ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? [])
                : [folder]
            for child in children where !excluding.contains(child.lastPathComponent) {
                let size = allocatedSize(of: child)
                if size > 0 { list.append(JunkItem.make(url: child, size: size)) }
            }
        }
        switch source {
        case .files(let roots, let extensions, let days, let minSize, let maxDepth):
            let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
            for root in roots {
                let rootURL = home.appendingPathComponent(root)
                let found = FileCollector.collect(in: rootURL, minSize: max(minSize, 1), cancel: CancelFlag()) { _ in }
                for file in found {
                    let depth = file.url.pathComponents.count - rootURL.pathComponents.count
                    guard depth <= maxDepth else { continue }
                    if !extensions.isEmpty && !extensions.contains(file.url.pathExtension.lowercased()) { continue }
                    if days > 0 && file.lastUsed > cutoff { continue }
                    list.append(JunkItem(url: file.url, size: file.size,
                                         label: file.name, detail: file.folder))
                }
            }
        case .foldersNamed(let name, let roots, let maxDepth):
            for root in roots {
                let rootURL = root.isEmpty ? home : home.appendingPathComponent(root)
                for url in findFolders(named: name, in: rootURL, maxDepth: maxDepth) {
                    let size = allocatedSize(of: url)
                    guard size > 0 else { continue }
                    let project = url.deletingLastPathComponent()
                    list.append(JunkItem(url: url, size: size, label: project.lastPathComponent,
                                         detail: project.path.replacingOccurrences(of: home.path, with: "~")))
                }
            }
        case nil:
            break
        }
        return list.sorted { $0.size > $1.size }
    }

    /// Breadth-limited search that skips Library, hidden folders and the inside of matches.
    private func findFolders(named name: String, in root: URL, maxDepth: Int) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        var queue: [(URL, Int)] = [(root, 0)]
        let skip: Set<String> = ["Library", "Applications", ".Trash", "Pictures", "Music", "Movies"]
        while !queue.isEmpty {
            let (folder, depth) = queue.removeFirst()
            let entries = (try? fm.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                options: [.skipsHiddenFiles])) ?? []
            for entry in entries {
                guard let v = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]),
                      v.isDirectory == true, v.isSymbolicLink != true, v.isPackage != true else { continue }
                if entry.lastPathComponent == name {
                    results.append(entry)
                } else if depth < maxDepth && !(depth == 0 && skip.contains(entry.lastPathComponent)) {
                    queue.append((entry, depth + 1))
                }
            }
        }
        return results
    }
}

struct JunkItem: Identifiable, Sendable {
    let url: URL
    let size: Int64
    /// A friendlier name than the file name, e.g. a simulator's device name.
    var label: String? = nil
    /// Second line under the name, e.g. where the item is.
    var detail: String? = nil
    /// The installed app this item belongs to, found from a bundle-ID folder name like com.spotify.client.
    var appName: String? = nil
    var appURL: URL? = nil

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var title: String { label ?? appName ?? name }
    var subtitle: String? { detail ?? (title != name ? name : nil) }

    /// Builds an item, naming simulator devices and device backups and finding the app behind bundle-ID folders.
    static func make(url: URL, size: Int64) -> JunkItem {
        var item = JunkItem(url: url, size: size)
        // iOS Simulator device folder.
        if let plist = NSDictionary(contentsOf: url.appendingPathComponent("device.plist")),
           let name = plist["name"] as? String {
            let runtime = (plist["runtime"] as? String)?
                .replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")
                .replacingOccurrences(of: "-", with: " ")
            item.label = name
            item.detail = [runtime, url.lastPathComponent].compactMap { $0 }.joined(separator: " · ")
            return item
        }
        // Finder (MobileSync) device backup.
        if let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")),
           let device = info["Device Name"] as? String {
            item.label = String(localized: "Backup of \(device)")
            if let date = info["Last Backup Date"] as? Date {
                item.detail = String(localized: "Last backed up \(date.formatted(date: .abbreviated, time: .omitted))")
            }
            return item
        }
        let name = url.deletingPathExtension().lastPathComponent
        if name.contains("."), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) {
            item.appURL = app
            item.appName = FileManager.default.displayName(atPath: app.path)
                .replacingOccurrences(of: ".app", with: "")
        }
        return item
    }
}

/// Selection state of a whole category.
enum CheckState {
    case none, some, all

    var symbol: String {
        switch self {
        case .none: return "square"
        case .some: return "minus.square.fill"
        case .all: return "checkmark.square.fill"
        }
    }
}

/// A checkbox that can also show a mixed state.
struct CheckBox: View {
    let state: CheckState
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: state.symbol)
                .font(.system(size: 16))
                .foregroundStyle(state == .none ? Color.secondary : SidebarSection.junk.color)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

@MainActor
final class JunkViewModel: ObservableObject {
    @Published var items: [String: [JunkItem]] = [:]
    /// The individual items that will be cleaned.
    @Published var chosen: Set<URL> = []
    @Published var search = ""
    @Published var expanded: Set<String> = []
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var lastResult: String?
    @Published var failures: [Trash.Failure] = []

    func size(of category: JunkCategory) -> Int64 {
        (items[category.id] ?? []).reduce(0) { $0 + $1.size }
    }

    var selectedSize: Int64 {
        items.values.joined().filter { chosen.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    var selectedCount: Int {
        items.values.joined().filter { chosen.contains($0.url) }.count
    }

    /// Items of a category that match the search text.
    func visibleItems(_ category: JunkCategory) -> [JunkItem] {
        let all = items[category.id] ?? []
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.name.localizedCaseInsensitiveContains(search) }
    }

    func state(of category: JunkCategory) -> CheckState {
        let all = items[category.id] ?? []
        let count = all.filter { chosen.contains($0.url) }.count
        if count == 0 { return .none }
        return count == all.count ? .all : .some
    }

    /// Selects every item of the category, or clears them when all are already selected.
    func toggle(_ category: JunkCategory) {
        let urls = (items[category.id] ?? []).map(\.url)
        if state(of: category) == .all {
            chosen.subtract(urls)
        } else {
            chosen.formUnion(urls)
        }
    }

    func toggle(_ item: JunkItem) {
        if chosen.contains(item.url) { chosen.remove(item.url) } else { chosen.insert(item.url) }
    }

    func scan() {
        isScanning = true
        lastResult = nil
        failures = []
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [String: [JunkItem]] in
                var found: [String: [JunkItem]] = [:]
                let lock = NSLock()
                let categories = JunkCategory.all
                let exclusions = Exclusions.current()
                DispatchQueue.concurrentPerform(iterations: categories.count) { index in
                    let list = categories[index].findItems().filter { !exclusions.contains($0.url) }
                    lock.lock(); found[categories[index].id] = list; lock.unlock()
                }
                return found
            }.value
            self.items = found
            // Pre-select the categories that are safe to clean; everything can be adjusted item by item.
            self.chosen = Set(JunkCategory.all.filter(\.recommended).flatMap { found[$0.id] ?? [] }.map(\.url))
            self.isScanning = false
            self.hasScanned = true
        }
    }

    func clean() {
        var blocked: [Trash.Failure] = []
        var picked: [JunkItem] = []
        for category in JunkCategory.all {
            let chosenHere = (items[category.id] ?? []).filter { chosen.contains($0.url) }
            if chosenHere.isEmpty { continue }
            if let bundleID = category.requiresQuit,
               !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                blocked += chosenHere.map {
                    Trash.Failure(url: $0.url, message: String(localized: "Quit the app that uses this first, then clean again."))
                }
                continue
            }
            picked += chosenHere
        }
        let urls = picked.map(\.url)
        let sizes = Dictionary(picked.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
        isScanning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { Trash.move(urls, sizes: sizes, reason: "Junk Cleaner") }.value
            let freed = result.moved.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
            let moved = Set(result.moved)
            for key in self.items.keys {
                self.items[key]?.removeAll { moved.contains($0.url) }
            }
            self.failures = blocked + result.failed
            self.lastResult = String(localized: "Moved \(formatBytes(freed)) to the Trash. Empty the Trash to free the space.")
            self.chosen.subtract(moved)
            self.isScanning = false
        }
    }
}

struct JunkCleanerView: View {
    @ObservedObject var model: JunkViewModel
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            if !model.hasScanned && !model.isScanning {
                intro
            } else {
                TextField("Filter items, e.g. Spotify or Xcode", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                List {
                    ForEach(JunkCategory.groups, id: \.self) { group in
                        Section {
                            ForEach(JunkCategory.all.filter { $0.group == group }) { category in
                                categoryRow(category)
                            }
                        } header: {
                            Text(LocalizedStringKey(group)).font(.headline).foregroundStyle(SidebarSection.junk.color)
                        }
                    }
                    if !model.failures.isEmpty {
                        Section("Some items could not be moved (\(model.failures.count))") {
                            ForEach(model.failures.prefix(50)) { failure in
                                VStack(alignment: .leading) {
                                    Text(failure.url.path).font(.caption).lineLimit(1).truncationMode(.middle)
                                    Text(failure.message).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Divider()
                bottomBar
            }
        }
        .navigationTitle("Junk Cleaner")
        .toolbar {
            Button { model.scan() } label: { Label("Scan Again", systemImage: "arrow.clockwise") }
                .disabled(model.isScanning)
        }
        .confirmationDialog("Move \(formatBytes(model.selectedSize)) of junk to the Trash?", isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) { model.clean() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Quit other apps first so they are not using their caches. You can put items back from the Trash.")
        }
    }

    private var intro: some View {
        EmptyState(section: .junk, title: "Find junk you can safely remove",
                   message: "Caches, logs and developer build data that apps recreate on their own.") {
            Button("Scan for Junk") { model.scan() }.buttonStyle(.gradient(.junk))
        }
    }

    private func categoryRow(_ category: JunkCategory) -> some View {
        let items = model.items[category.id] ?? []
        let visible = model.visibleItems(category)
        let isExpanded = Binding(
            get: { model.expanded.contains(category.id) || (!model.search.isEmpty && !visible.isEmpty) },
            set: { on in
                if on { model.expanded.insert(category.id) } else { model.expanded.remove(category.id) }
            })
        return DisclosureGroup(isExpanded: isExpanded) {
            ForEach(visible) { item in
                itemRow(item)
            }
        } label: {
            HStack(spacing: 10) {
                CheckBox(state: model.state(of: category), disabled: items.isEmpty) { model.toggle(category) }
                    .help("Select or clear every item in this category")
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.tileGradient(JunkCategory.all.firstIndex(of: category) ?? 0))
                    .frame(width: 32, height: 32)
                    .overlay(Image(systemName: category.icon).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.navyDeep))
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(category.title)).font(.headline)
                    Text(LocalizedStringKey(category.detail)).font(.caption).foregroundStyle(.secondary)
                    if category.needsFullDiskAccess {
                        NeedsFullDiskAccessHint()
                    }
                    if !items.isEmpty {
                        let picked = items.filter { model.chosen.contains($0.url) }.count
                        Text("\(picked) of \(items.count) items selected · click the arrow to choose")
                            .font(.caption2).foregroundStyle(SidebarSection.junk.color)
                    }
                }
                Spacer()
                Pill(text: model.isScanning && items.isEmpty ? "…" : formatBytes(model.size(of: category)),
                     color: items.isEmpty ? .secondary : SidebarSection.junk.color)
            }
            .padding(.vertical, 4)
        }
    }

    private func itemRow(_ item: JunkItem) -> some View {
        HStack(spacing: 8) {
            CheckBox(state: model.chosen.contains(item.url) ? .all : .none) { model.toggle(item) }
            Image(nsImage: NSWorkspace.shared.icon(forFile: (item.appURL ?? item.url).path))
                .resizable().frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                if let subtitle = item.subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Text(formatBytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }

    private var bottomBar: some View {
        HStack {
            if model.isScanning {
                ProgressView().controlSize(.small)
                Text("Working…").foregroundStyle(.secondary)
            } else if let result = model.lastResult {
                Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text("\(model.selectedCount) items selected: ") + Text(formatBytes(model.selectedSize)).bold().foregroundColor(SidebarSection.junk.color)
            }
            Spacer()
            Button {
                confirm = true
            } label: {
                Label("Clean \(formatBytes(model.selectedSize))", systemImage: "sparkles")
            }
                .buttonStyle(.gradient(.junk, compact: true))
                .disabled(model.isScanning || model.selectedSize == 0)
        }
        .padding(10)
    }
}
