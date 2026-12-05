import SwiftUI
import AppKit

/// Whether macOS lets Hoardless read protected folders (Mail, Messages, Safari, iPhone backups…).
/// Without Full Disk Access those folders look empty, so some junk and big files can't be found.
@MainActor
final class FullDiskAccess: ObservableObject {
    static let shared = FullDiskAccess()

    @Published private(set) var isGranted = true

    private init() {
        refresh()
        _ = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { _ in
            Task { @MainActor in FullDiskAccess.shared.refresh() }
        }
    }

    func refresh() {
        isGranted = Self.check()
    }

    /// Folders in the home folder that only apps with Full Disk Access can list.
    nonisolated static let protectedFolders = [
        "Library/Safari", "Library/Mail", "Library/Messages", "Library/Containers/com.apple.stocks",
        "Library/Application Support/MobileSync",
    ]

    /// Tries to list folders macOS protects. When one exists but can't be read, access is missing.
    /// When none exist there is nothing to test, and nothing hidden either.
    nonisolated static func check(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let fm = FileManager.default
        var sawProtected = false
        for path in protectedFolders {
            let url = home.appendingPathComponent(path)
            guard fm.fileExists(atPath: url.path) else { continue }
            sawProtected = true
            if (try? fm.contentsOfDirectory(atPath: url.path)) != nil { return true }
        }
        return !sawProtected
    }

    /// Opens System Settings at Privacy & Security > Full Disk Access.
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Shows the app in Finder so it can be dragged into the Full Disk Access list.
    static func revealApp() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}

/// Banner shown above every screen while Full Disk Access is missing.
struct FullDiskAccessBanner: View {
    @ObservedObject var access = FullDiskAccess.shared
    @AppStorage("fullDiskAccessBannerDismissed") private var dismissed = false
    @State private var showSteps = false

    var body: some View {
        if !access.isGranted && !dismissed {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.mint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Give Hoardless Full Disk Access to find everything").font(.headline)
                        Text("macOS hides Mail, Messages, Safari and iPhone backups from apps without it, so those folders look empty.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer()
                    Button("Not Now") { dismissed = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.7))
                    Button("Open Settings") {
                        FullDiskAccess.openSettings()
                        showSteps = true
                    }
                    .buttonStyle(GradientButtonStyle(gradient: Theme.brand, compact: true))
                }
                if showSteps {
                    FullDiskAccessSteps()
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.leading, 34)
                }
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(Theme.night)
        }
    }
}

/// Short how-to for the Full Disk Access list in System Settings.
struct FullDiskAccessSteps: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("1. In the Full Disk Access list, turn on Hoardless. If it isn't listed, click + and pick it, or drag it in:")
            Button("Show Hoardless in Finder") { FullDiskAccess.revealApp() }
                .buttonStyle(.link)
            Text("2. Come back here. Hoardless checks again by itself.")
            Text("Hoardless is not signed by Apple, so macOS may ask again after you install an update.")
                .foregroundStyle(.secondary)
        }
    }
}

/// Small inline hint for a feature that needs Full Disk Access.
struct NeedsFullDiskAccessHint: View {
    @ObservedObject var access = FullDiskAccess.shared

    var body: some View {
        if !access.isGranted {
            Button {
                FullDiskAccess.openSettings()
            } label: {
                Label("Needs Full Disk Access. Open Settings", systemImage: "lock.fill")
            }
            .buttonStyle(.link)
            .font(.caption2)
        }
    }
}
