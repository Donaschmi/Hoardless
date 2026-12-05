import SwiftUI
import AppKit

/// Checks GitHub Releases for a newer version. Hoardless isn't signed by Apple, so it can't
/// update itself: it links to the release page. Only the public releases API is called;
/// nothing about this Mac is sent.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    static let autoCheckKey = "checkForUpdates"
    static let lastCheckKey = "lastUpdateCheck"
    static let skippedVersionKey = "skippedUpdateVersion"
    static let releasesAPI = URL(string: "https://api.github.com/repos/Donaschmi/Hoardless/releases/latest")!

    struct Release: Equatable {
        let version: String
        let page: URL
        let notes: String
    }

    @Published private(set) var available: Release?
    @Published private(set) var isChecking = false
    /// Result of the last check started by hand, for Settings.
    @Published private(set) var status: String?

    private let defaults = UserDefaults.standard

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Checks at most once a day, when automatic checks are on (off by default: Hoardless stays offline unless asked).
    func checkIfDue() {
        defaults.register(defaults: [Self.autoCheckKey: false])
        guard defaults.bool(forKey: Self.autoCheckKey) else { return }
        let last = defaults.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        check(manual: false)
    }

    func check(manual: Bool) {
        guard !isChecking else { return }
        isChecking = true
        if manual { status = nil }
        Task {
            defer { isChecking = false }
            do {
                var request = URLRequest(url: Self.releasesAPI)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("Hoardless", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: request)
                defaults.set(Date(), forKey: Self.lastCheckKey)
                guard let release = Self.parse(data) else {
                    if manual { status = String(localized: "Couldn't read the latest release.") }
                    return
                }
                if Self.isNewer(release.version, than: currentVersion) {
                    if manual || defaults.string(forKey: Self.skippedVersionKey) != release.version {
                        available = release
                    }
                    if manual { status = String(localized: "Hoardless \(release.version) is available.") }
                } else if manual {
                    status = String(localized: "You have the latest version (\(currentVersion)).")
                }
            } catch {
                if manual { status = String(localized: "Couldn't check for updates: \(error.localizedDescription)") }
            }
        }
    }

    func skip() {
        if let available { defaults.set(available.version, forKey: Self.skippedVersionKey) }
        available = nil
    }

    func openReleasePage() {
        if let available { NSWorkspace.shared.open(available.page) }
    }

    nonisolated static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:))
        else { return nil }
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: version, page: page, notes: json["body"] as? String ?? "")
    }

    /// Compares dotted version numbers: 0.10.0 is newer than 0.9.2.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let b = current.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Banner shown when a newer version is out.
struct UpdateBanner: View {
    @ObservedObject var updates = UpdateChecker.shared

    var body: some View {
        if let release = updates.available {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(Theme.mint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hoardless \(release.version) is available").font(.headline)
                    Text("You have \(updates.currentVersion). Download the new version from GitHub and drag it to Applications.")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Button("Skip This Version") { updates.skip() }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                Button("Download") { updates.openReleasePage() }
                    .buttonStyle(GradientButtonStyle(gradient: Theme.brand, compact: true))
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(Theme.night)
        }
    }
}

/// Settings section for update checks.
struct UpdateSettings: View {
    @ObservedObject var updates = UpdateChecker.shared
    @AppStorage(UpdateChecker.autoCheckKey) private var autoCheck = false

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates once a day", isOn: $autoCheck)
            HStack {
                Button("Check Now") { updates.check(manual: true) }.disabled(updates.isChecking)
                if updates.isChecking { ProgressView().controlSize(.small) }
                if let status = updates.status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Asks GitHub for the latest release. Nothing about your Mac is sent. You can also install and update with Homebrew: brew install --cask donaschmi/hoardless/hoardless")
                .font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
