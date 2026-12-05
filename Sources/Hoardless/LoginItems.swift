import SwiftUI
import AppKit

/// A launch agent or daemon: a background program macOS starts at login or at boot.
struct LaunchItem: Identifiable, Hashable, Sendable {
    enum Scope: String, Sendable {
        case user = "Your account"
        case allUsers = "All users"
        case system = "System (daemon)"
    }

    let plist: URL
    let label: String
    let program: String?
    let scope: Scope
    let runAtLoad: Bool
    let keepAlive: Bool
    let appName: String?
    let appURL: URL?
    var isLoaded: Bool

    var id: URL { plist }
    var title: String { appName ?? label }
    var isEditable: Bool { scope == .user }
    /// Program no longer exists, typically left behind by an app you deleted.
    var isOrphan: Bool {
        guard let program, program.hasPrefix("/") else { return false }
        return !FileManager.default.fileExists(atPath: program)
    }
}

enum LaunchItemFinder {
    static func all() -> [LaunchItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let places: [(URL, LaunchItem.Scope)] = [
            (home.appendingPathComponent("Library/LaunchAgents"), .user),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .allUsers),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .system),
        ]
        let loaded = loadedLabels()
        var items: [LaunchItem] = []
        for (folder, scope) in places {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "plist" {
                guard let dict = NSDictionary(contentsOf: file) else { continue }
                let label = dict["Label"] as? String ?? file.deletingPathExtension().lastPathComponent
                let program = dict["Program"] as? String ?? (dict["ProgramArguments"] as? [String])?.first
                let (appName, appURL) = owningApp(label: label, program: program)
                let keepAlive: Bool = (dict["KeepAlive"] as? Bool) ?? (dict["KeepAlive"] is NSDictionary)
                items.append(LaunchItem(
                    plist: file, label: label, program: program, scope: scope,
                    runAtLoad: dict["RunAtLoad"] as? Bool ?? false, keepAlive: keepAlive,
                    appName: appName, appURL: appURL,
                    isLoaded: scope == .system ? false : loaded.contains(label)))
            }
        }
        return items.sorted { ($0.scope.rawValue, $0.title.lowercased()) < ($1.scope.rawValue, $1.title.lowercased()) }
    }

    /// Finds the app an agent belongs to, from its program path or its label.
    private static func owningApp(label: String, program: String?) -> (String?, URL?) {
        if let program, let range = program.range(of: ".app/") {
            let appPath = String(program[..<range.lowerBound]) + ".app"
            if FileManager.default.fileExists(atPath: appPath) {
                let url = URL(fileURLWithPath: appPath)
                return (url.deletingPathExtension().lastPathComponent, url)
            }
        }
        // Labels often start with the app's bundle ID: com.google.keystone.agent → com.google.Keystone…
        let parts = label.split(separator: ".")
        if parts.count >= 3 {
            for count in stride(from: parts.count, through: 3, by: -1) {
                let candidate = parts.prefix(count).joined(separator: ".")
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) {
                    return (url.deletingPathExtension().lastPathComponent, url)
                }
            }
        }
        return (nil, nil)
    }

    /// Labels of the agents loaded in this login session (`launchctl list`).
    private static func loadedLabels() -> Set<String> {
        guard let output = run("/bin/launchctl", ["list"]).output else { return [] }
        var labels = Set<String>()
        for line in output.split(separator: "\n").dropFirst() {
            if let label = line.split(separator: "\t").last { labels.insert(String(label)) }
        }
        return labels
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return (-1, nil)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8))
    }

    /// Stops a user agent now and moves its file to the Trash so it doesn't start again.
    /// Putting it back from Cleanup History turns it on again at next login.
    static func turnOff(_ item: LaunchItem) -> Trash.Failure? {
        guard item.isEditable else {
            return Trash.Failure(url: item.plist, message: String(localized: "Items for all users need an administrator. Use Show in Finder."))
        }
        run("/bin/launchctl", ["bootout", "gui/\(getuid())", item.plist.path])
        let result = Trash.move([item.plist], reason: "Login Items · \(item.title)")
        return result.failed.first
    }
}

@MainActor
final class LoginItemsViewModel: ObservableObject {
    @Published var items: [LaunchItem] = []
    @Published var isLoading = false
    @Published var message: String?

    func load() {
        isLoading = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { LaunchItemFinder.all() }.value
            self.items = found
            self.isLoading = false
        }
    }

    func turnOff(_ item: LaunchItem) {
        if let failure = LaunchItemFinder.turnOff(item) {
            message = String(localized: "Couldn't turn off \(item.title): \(failure.message)")
        } else {
            message = String(localized: "Turned off \(item.title). You can turn it back on from Cleanup History.")
            items.removeAll { $0.id == item.id }
        }
    }
}

struct LoginItemsView: View {
    @ObservedObject var model: LoginItemsViewModel
    @State private var pending: LaunchItem?

    private var scopes: [LaunchItem.Scope] { [.user, .allUsers, .system] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(SidebarSection.startup.color)
                Text("Apps you added yourself to start at login are listed in System Settings.")
                    .font(.callout)
                Spacer()
                Button("Open Login Items Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .padding(10)
            Divider()
            List {
                ForEach(scopes, id: \.self) { scope in
                    let rows = model.items.filter { $0.scope == scope }
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { item in row(item) }
                        } header: {
                            (Text(LocalizedStringKey(scope.rawValue)) + Text(verbatim: " (\(rows.count))")).font(.headline)
                                .foregroundStyle(SidebarSection.startup.color)
                        }
                    }
                }
            }
            .overlay { if model.isLoading { ProgressView() } }
            if let message = model.message {
                Divider()
                Label(message, systemImage: "power.circle").padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle("Login Items")
        .toolbar {
            Button { model.load() } label: { Label("Reload", systemImage: "arrow.clockwise") }
        }
        .onAppear { if model.items.isEmpty { model.load() } }
        .confirmationDialog("Turn off \(pending?.title ?? "")?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Turn Off", role: .destructive) {
                if let item = pending { model.turnOff(item) }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("It stops now and won't start at login. Its file goes to the Trash, so you can put it back from Cleanup History.")
        }
    }

    private func row(_ item: LaunchItem) -> some View {
        HStack(spacing: 10) {
            Group {
                if let app = item.appURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
                } else {
                    Image(systemName: "gearshape.2.fill").resizable().scaledToFit()
                        .foregroundStyle(SidebarSection.startup.gradient)
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium)
                    if item.isLoaded { Pill(text: String(localized: "Running"), color: .green) }
                    if item.isOrphan { Pill(text: String(localized: "App missing"), color: .orange) }
                }
                Text(item.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let program = item.program {
                    Text(program).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            if item.runAtLoad { Text("At login").font(.caption).foregroundStyle(.secondary) }
            if item.keepAlive { Text("Always on").font(.caption).foregroundStyle(.secondary) }
            Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([item.plist]) }
            if item.isEditable {
                Button("Turn Off…") { pending = item }
                    .buttonStyle(.gradient(.startup, compact: true))
            }
        }
        .padding(.vertical, 2)
    }
}
