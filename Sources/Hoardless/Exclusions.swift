import SwiftUI

/// Folders the user never wants scanned or suggested for removal (Settings › Never Scan).
enum Exclusions {
    static let defaultsKey = "excludedFolders"

    static var paths: [String] {
        get { UserDefaults.standard.stringArray(forKey: defaultsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// A snapshot that is safe to use from background threads.
    static func current() -> ExclusionSet { ExclusionSet(paths: paths) }
}

struct ExclusionSet: Sendable {
    private let prefixes: [String]
    let isEmpty: Bool

    init(paths: [String]) {
        let cleaned = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        prefixes = cleaned
        isEmpty = cleaned.isEmpty
    }

    /// True for an excluded folder and everything inside it.
    func contains(path: String) -> Bool {
        guard !isEmpty else { return false }
        return prefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    func contains(_ url: URL) -> Bool {
        isEmpty ? false : contains(path: url.standardizedFileURL.path)
    }
}

/// Settings section listing the excluded folders.
struct ExclusionsSettings: View {
    @State private var paths = Exclusions.paths

    var body: some View {
        Section {
            if paths.isEmpty {
                Text("No folders. Add folders you never want Hoardless to scan or suggest removing, like a backup drive's folder or a project you keep as is.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(paths, id: \.self) { path in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 16, height: 16)
                    Text(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        update(paths.filter { $0 != path })
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Scan this folder again")
                }
            }
            Button("Add Folder…") {
                if let url = pickFolder(startingAt: nil, prompt: String(localized: "Never Scan")) {
                    update(paths + [url.standardizedFileURL.path])
                }
            }
        } header: {
            Text("Never scan")
        }
    }

    private func update(_ new: [String]) {
        var seen = Set<String>()
        paths = new.filter { seen.insert($0).inserted }
        Exclusions.paths = paths
        // Earlier scans may include these folders.
        ScanIndex.shared.invalidate()
    }
}
