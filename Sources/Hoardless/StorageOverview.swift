import SwiftUI
import AppKit

/// Splits the startup disk into what Hoardless can measure (apps, your home folder) and the rest,
/// which macOS calls "System Data": the system itself, swap and sleep images, caches outside your home,
/// local Time Machine snapshots and other users' files.
@MainActor
final class StorageOverviewModel: ObservableObject {
    @Published private(set) var total: Int64 = 0
    /// Truly free space.
    @Published private(set) var free: Int64 = 0
    /// Free space plus what macOS can purge on demand.
    @Published private(set) var available: Int64 = 0
    @Published private(set) var apps: Int64?
    @Published private(set) var home: Int64?
    @Published private(set) var trash: Int64?
    @Published private(set) var snapshots: [String]?
    @Published private(set) var isMeasuring = false
    @Published private(set) var itemsSeen = 0
    @Published private(set) var homeReusedFrom: Date?

    private var flag: CancelFlag?

    var used: Int64 { max(total - free, 0) }
    var purgeable: Int64 { max(available - free, 0) }
    /// Used space Hoardless can't attribute to apps or your home folder.
    var systemAndOther: Int64? {
        guard let apps, let home else { return nil }
        return max(used - apps - home - purgeable, 0)
    }

    func refresh(fresh: Bool = false) {
        flag?.cancel()
        let flag = CancelFlag()
        self.flag = flag
        readVolume()
        isMeasuring = true
        itemsSeen = 0
        apps = nil
        home = nil
        trash = nil

        let box = WeakBox(self)
        Task {
            async let appsSize = Task.detached(priority: .utility) {
                allocatedSize(of: URL(fileURLWithPath: "/Applications"), cancel: flag)
            }.value
            async let snapshotList = Task.detached(priority: .utility) { Self.localSnapshots() }.value

            let homeURL = FileManager.default.homeDirectoryForCurrentUser
            let reuse = fresh ? nil : ScanIndex.shared.node(for: homeURL)
            let tree = await IndexedFiles.tree(for: homeURL, fresh: fresh, cancel: flag) { n in
                Task { @MainActor in box.value?.itemsSeen = n }
            }
            let measuredApps = await appsSize
            let foundSnapshots = await snapshotList
            guard !flag.isCancelled else { return }
            self.home = tree?.size
            self.homeReusedFrom = reuse == nil ? nil : ScanIndex.shared.date
            self.trash = tree?.descendant(at: homeURL.appendingPathComponent(".Trash"))?.size
            self.apps = measuredApps
            self.snapshots = foundSnapshots
            self.isMeasuring = false
        }
    }

    func stop() {
        flag?.cancel()
        isMeasuring = false
    }

    private func readVolume() {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return }
        total = Int64(values.volumeTotalCapacity ?? 0)
        free = Int64(values.volumeAvailableCapacity ?? 0)
        available = max(values.volumeAvailableCapacityForImportantUsage ?? 0, free)
    }

    /// Names of local Time Machine snapshots on the startup disk (`tmutil listlocalsnapshots /`).
    nonisolated static func localSnapshots() -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        process.arguments = ["listlocalsnapshots", "/"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return parseSnapshots(String(decoding: data, as: UTF8.self))
    }

    nonisolated static func parseSnapshots(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple.TimeMachine.") }
    }
}

struct StorageOverviewView: View {
    @ObservedObject var model: StorageOverviewModel

    private struct Segment: Identifiable {
        let id: String
        let label: String
        let size: Int64
        let colors: [Color]
        let detail: String
    }

    private var segments: [Segment] {
        var list: [Segment] = []
        if let apps = model.apps {
            list.append(Segment(id: "apps", label: String(localized: "Applications"), size: apps, colors: [Theme.palette[1].0, Theme.palette[1].1],
                                detail: String(localized: "Everything in /Applications.")))
        }
        if let home = model.home {
            list.append(Segment(id: "home", label: String(localized: "Your home folder"), size: home, colors: [Theme.mint, Theme.teal],
                                detail: model.trash.map { String(localized: "Documents, downloads, app data and more. Includes \(formatBytes($0)) in the Trash.") }
                                    ?? String(localized: "Documents, downloads, app data and more.")))
        }
        if let other = model.systemAndOther {
            list.append(Segment(id: "system", label: String(localized: "System Data and other"), size: other,
                                colors: [Theme.palette[2].0, Theme.palette[2].1],
                                detail: String(localized: "macOS itself, swap and sleep files, caches outside your home folder, local Time Machine snapshots, other users' files, and folders Hoardless can't read.")))
        }
        if model.purgeable > 0 {
            list.append(Segment(id: "purgeable", label: String(localized: "Purgeable"), size: model.purgeable,
                                colors: [Theme.palette[5].0, Theme.palette[5].1],
                                detail: String(localized: "Space macOS frees by itself when needed: iCloud files it can download again, old snapshots and caches. Counted as available.")))
        }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summary
                bar
                legend
                snapshotsCard
            }
            .padding(20)
        }
        .navigationTitle("Storage Overview")
        .toolbar {
            Button { model.refresh(fresh: true) } label: { Label("Measure Again", systemImage: "arrow.clockwise") }
                .disabled(model.isMeasuring)
        }
        .onAppear { if model.total == 0 { model.refresh() } }
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(formatBytes(model.used)) used of \(formatBytes(model.total))").font(.title2.weight(.bold))
                Text("\(formatBytes(model.available)) available, of which \(formatBytes(model.free)) is free right now")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isMeasuring {
                ProgressView().controlSize(.small)
                (model.itemsSeen > 0 ? Text("Measuring… \(model.itemsSeen.formatted()) items") : Text("Measuring…"))
                    .foregroundStyle(.secondary)
                Button("Stop") { model.stop() }
            } else if let reused = model.homeReusedFrom {
                Text("Home folder from a scan \(reused.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var bar: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(segments) { segment in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: segment.colors, startPoint: .top, endPoint: .bottom))
                        .frame(width: width(of: segment.size, in: geo.size.width))
                        .help("\(segment.label): \(formatBytes(segment.size))")
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 28)
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.secondary.opacity(0.15)))
    }

    private func width(of size: Int64, in total: CGFloat) -> CGFloat {
        guard model.total > 0 else { return 0 }
        return max(2, total * CGFloat(Double(size) / Double(model.total)))
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(segments) { segment in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(LinearGradient(colors: segment.colors, startPoint: .top, endPoint: .bottom))
                        .frame(width: 12, height: 12)
                        .padding(.top, 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.label).font(.headline)
                        Text(segment.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(formatBytes(segment.size)).monospacedDigit().font(.headline)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(Color.secondary.opacity(0.3)).frame(width: 12, height: 12).padding(.top, 3)
                Text("Free").font(.headline)
                Spacer()
                Text(formatBytes(model.free)).monospacedDigit().font(.headline)
            }
            if model.isMeasuring && segments.isEmpty {
                Text("Adding up your apps and home folder. The first time can take a minute.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var snapshotsCard: some View {
        if let snapshots = model.snapshots {
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Label(snapshots.isEmpty ? String(localized: "No local Time Machine snapshots")
                          : String(localized: "\(snapshots.count) local Time Machine snapshot(s)"),
                          systemImage: "clock.arrow.2.circlepath")
                        .font(.headline)
                    Text("Time Machine keeps hourly snapshots on your disk while your backup disk isn't connected. They count as System Data, and macOS deletes them by itself after 24 hours or when space runs low.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !snapshots.isEmpty {
                        Text(snapshots.suffix(5).map { $0.replacingOccurrences(of: "com.apple.TimeMachine.", with: "") }
                            .joined(separator: ", "))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                        Button("Open Time Machine Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
