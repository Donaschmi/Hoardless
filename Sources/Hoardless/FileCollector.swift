import Foundation
import AppKit
import SwiftUI

/// A regular file found while searching a folder.
struct FoundFile: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int64
    let modified: Date
    let opened: Date
    /// How the file's data is shared with hard links and APFS clones.
    var storage = StorageInfo()

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var folder: String { url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    /// The most recent time the file was changed or opened.
    var lastUsed: Date { max(modified, opened) }
}

enum FileCollector {
    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .fileSizeKey, .contentModificationDateKey, .contentAccessDateKey,
    ] + StorageInfo.resourceKeys

    /// Lists every regular file under `root` that is at least `minSize` bytes (on disk).
    /// Skips the insides of packages (apps, Photos libraries...) so a part of one is never offered for deletion.
    static func collect(in root: URL, minSize: Int64, cancel: CancelFlag,
                        progress: @Sendable (Int) -> Void) -> [FoundFile] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants], errorHandler: { _, _ in true })
        else { return [] }

        var found: [FoundFile] = []
        var seen = 0
        let exclusions = Exclusions.current()
        for case let url as URL in enumerator {
            if cancel.isCancelled { break }
            seen += 1
            if seen % 5000 == 0 { progress(seen) }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true, exclusions.contains(url) {
                enumerator.skipDescendants()
                continue
            }
            guard v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? v.fileSize ?? 0)
            guard size >= minSize else { continue }
            found.append(FoundFile(
                url: url, size: size,
                modified: v.contentModificationDate ?? .distantPast,
                opened: v.contentAccessDate ?? .distantPast,
                storage: StorageInfo.read(url, values: v)))
        }
        progress(seen)
        return found
    }

    /// Lists regular files of at least `minSize` bytes in a scanned tree, without the insides of packages.
    /// Uses each file's own size, so both paths of a hard link are listed (see `droppingHardLinks`).
    static func files(in node: FileNode, minSize: Int64) -> [FoundFile] {
        var found: [FoundFile] = []
        var stack: [FileNode] = [node]
        while let current = stack.popLast() {
            if !current.isDirectory {
                if current.allocated >= minSize {
                    found.append(FoundFile(url: current.url, size: current.allocated, modified: current.modified,
                                           opened: current.accessed, storage: current.storage))
                }
                continue
            }
            if current.isPackage && current !== node { continue }
            stack.append(contentsOf: current.children)
        }
        return found
    }

    /// Keeps one path per hard-linked file: the other paths point at the same data, so listing them
    /// again would count the same space twice.
    static func droppingHardLinks(_ files: [FoundFile]) -> [FoundFile] {
        var seen = Set<StorageKey>()
        return files.filter { file in
            guard file.storage.linkCount > 1, file.storage.inode != 0 else { return true }
            return seen.insert(.inode(device: file.storage.device, inode: file.storage.inode)).inserted
        }
    }
}

/// Shows a folder picker and returns the chosen folder.
@MainActor
func pickFolder(startingAt start: URL?, prompt: String = String(localized: "Choose")) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = prompt
    panel.directoryURL = start ?? FileManager.default.homeDirectoryForCurrentUser
    return panel.runModal() == .OK ? panel.url : nil
}

/// Header with the folder being searched and buttons to change it and start a scan.
struct FolderScanHeader: View {
    let folder: URL
    let isScanning: Bool
    /// When the shown results came from an earlier scan.
    var reusedFrom: Date? = nil
    let onChange: @MainActor (URL) -> Void
    let onScan: @MainActor () -> Void
    let onStop: @MainActor () -> Void

    var body: some View {
        HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
                .resizable().frame(width: 20, height: 20)
            Text(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .lineLimit(1).truncationMode(.middle)
            Button("Change…") {
                if let url = pickFolder(startingAt: folder) { onChange(url) }
            }
            .disabled(isScanning)
            Spacer()
            if let reusedFrom, !isScanning {
                Text("From a scan \(reusedFrom.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("Hoardless reused a recent scan. Click Scan to look again.")
            }
            if isScanning {
                Button("Stop") { onStop() }
            } else {
                Button("Scan") { onScan() }.buttonStyle(GradientButtonStyle(gradient: Theme.brand, compact: true))
            }
        }
        .padding(10)
    }
}


/// Invisible button that toggles Quick Look on the selected item with the Space bar.
struct QuickLookShortcut: View {
    @Binding var preview: URL?
    let selected: URL?

    var body: some View {
        Button("Quick Look") {
            preview = preview == nil ? selected : nil
        }
        .keyboardShortcut(.space, modifiers: [])
        .disabled(selected == nil && preview == nil)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
