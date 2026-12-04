import SwiftUI
import AppKit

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

    var urls: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return folders.map { home.appendingPathComponent($0) }
    }

    static let all: [JunkCategory] = [
        JunkCategory(id: "caches", title: "App caches",
                     detail: "Temporary files apps keep to load faster. Apps rebuild them. Quit apps first for best results.",
                     icon: "shippingbox", folders: ["Library/Caches"], recommended: true),
        JunkCategory(id: "logs", title: "Log files",
                     detail: "Diagnostic logs written by apps.",
                     icon: "doc.text", folders: ["Library/Logs"], recommended: true),
        JunkCategory(id: "xcode-derived", title: "Xcode build data",
                     detail: "DerivedData: intermediate build products. Xcode rebuilds them on the next build.",
                     icon: "hammer", folders: ["Library/Developer/Xcode/DerivedData"], recommended: true),
        JunkCategory(id: "xcode-device", title: "Old iOS device support",
                     detail: "Debug symbols for iOS versions of devices you connected. Re-downloaded when you connect that device again.",
                     icon: "iphone", folders: ["Library/Developer/Xcode/iOS DeviceSupport",
                                               "Library/Developer/Xcode/watchOS DeviceSupport"], recommended: false),
        JunkCategory(id: "simulator-caches", title: "Simulator caches",
                     detail: "Caches of the iOS Simulator.",
                     icon: "ipad.and.iphone", folders: ["Library/Developer/CoreSimulator/Caches"], recommended: true),
        JunkCategory(id: "dev-caches", title: "Developer package caches",
                     detail: "Downloaded packages for npm, Gradle, CocoaPods and Cargo. Re-downloaded when needed.",
                     icon: "cube.box", folders: [".npm/_cacache", ".gradle/caches", ".cocoapods/repos", ".cargo/registry/cache"],
                     recommended: false),
        JunkCategory(id: "docker", title: "Docker Desktop disk image",
                     detail: "Docker.raw holds ALL your Docker images, containers and volumes. Removing it gives you a fresh, empty Docker. Docker Desktop must be quit first.",
                     icon: "shippingbox.circle",
                     folders: ["Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"],
                     recommended: false, requiresQuit: "com.docker.docker"),
    ]
}

struct JunkItem: Identifiable {
    let url: URL
    let size: Int64
    var id: URL { url }
}

@MainActor
final class JunkViewModel: ObservableObject {
    @Published var items: [String: [JunkItem]] = [:]
    @Published var selected: Set<String> = []
    @Published var expanded: Set<String> = []
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var lastResult: String?
    @Published var failures: [Trash.Failure] = []

    func size(of category: JunkCategory) -> Int64 {
        (items[category.id] ?? []).reduce(0) { $0 + $1.size }
    }

    var selectedSize: Int64 {
        JunkCategory.all.filter { selected.contains($0.id) }.reduce(0) { $0 + size(of: $1) }
    }

    func scan() {
        isScanning = true
        lastResult = nil
        failures = []
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [String: [JunkItem]] in
                var found: [String: [JunkItem]] = [:]
                for category in JunkCategory.all {
                    var list: [JunkItem] = []
                    for folder in category.urls {
                        var isDir: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) else { continue }
                        let children = isDir.boolValue
                            ? ((try? FileManager.default.contentsOfDirectory(
                                at: folder, includingPropertiesForKeys: nil, options: [])) ?? [])
                            : [folder]
                        for child in children {
                            let size = allocatedSize(of: child)
                            if size > 0 { list.append(JunkItem(url: child, size: size)) }
                        }
                    }
                    found[category.id] = list.sorted { $0.size > $1.size }
                }
                return found
            }.value
            self.items = found
            self.selected = Set(JunkCategory.all.filter { $0.recommended && !(found[$0.id] ?? []).isEmpty }.map(\.id))
            self.isScanning = false
            self.hasScanned = true
        }
    }

    func clean() {
        var blocked: [Trash.Failure] = []
        let categories = JunkCategory.all.filter { category in
            guard selected.contains(category.id) else { return false }
            if let bundleID = category.requiresQuit,
               !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                blocked += (items[category.id] ?? []).map {
                    Trash.Failure(url: $0.url, message: "Quit the app that uses this first, then clean again.")
                }
                return false
            }
            return true
        }
        let urls = categories.flatMap { items[$0.id] ?? [] }.map(\.url)
        let sizes = Dictionary(uniqueKeysWithValues: categories.flatMap { items[$0.id] ?? [] }.map { ($0.url, $0.size) })
        isScanning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { Trash.move(urls) }.value
            let freed = result.moved.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
            let moved = Set(result.moved)
            for key in self.items.keys {
                self.items[key]?.removeAll { moved.contains($0.url) }
            }
            self.failures = blocked + result.failed
            self.lastResult = "Moved \(formatBytes(freed)) to the Trash. Empty the Trash to free the space."
            self.selected = []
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
                List {
                    ForEach(JunkCategory.all) { category in
                        categoryRow(category)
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
        let isOn = Binding(
            get: { model.selected.contains(category.id) },
            set: { on in
                if on { model.selected.insert(category.id) } else { model.selected.remove(category.id) }
            })
        let isExpanded = Binding(
            get: { model.expanded.contains(category.id) },
            set: { on in
                if on { model.expanded.insert(category.id) } else { model.expanded.remove(category.id) }
            })
        return DisclosureGroup(isExpanded: isExpanded) {
            ForEach(items.prefix(100)) { item in
                HStack {
                    Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(formatBytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
                }
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                }
            }
            if items.count > 100 {
                Text("and \(items.count - 100) more…").foregroundStyle(.secondary)
            }
        } label: {
            HStack(spacing: 10) {
                Toggle("", isOn: isOn).labelsHidden().disabled(items.isEmpty)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.tileGradient(JunkCategory.all.firstIndex(of: category) ?? 0))
                    .frame(width: 32, height: 32)
                    .overlay(Image(systemName: category.icon).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.navyDeep))
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title).font(.headline)
                    Text(category.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Pill(text: model.isScanning && items.isEmpty ? "…" : formatBytes(model.size(of: category)),
                     color: items.isEmpty ? .secondary : SidebarSection.junk.color)
            }
            .padding(.vertical, 4)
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
                Text("Selected: ") + Text(formatBytes(model.selectedSize)).bold().foregroundColor(SidebarSection.junk.color)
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
