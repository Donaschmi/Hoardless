import SwiftUI
import AppKit
import QuickLook
import ImageIO

/// A photo with its perceptual fingerprint.
struct PhotoInfo: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int64
    let modified: Date
    let pixels: Int
    let hash: UInt64

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var folder: String { url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}

struct PhotoGroup: Identifiable, Sendable {
    let id = UUID()
    var photos: [PhotoInfo]
    /// Space freed by keeping only the best photo.
    var reclaimable: Int64 { photos.dropFirst().reduce(0) { $0 + $1.size } }
}

enum SimilarPhotoFinder {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "webp", "bmp"]

    /// Difference hash: shrink to 9×8 grey pixels and compare neighbours. Similar images get hashes
    /// that differ in only a few bits, even after resizing, recompression or small edits.
    static func dHash(_ url: URL) -> (hash: UInt64, pixels: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        var gray = [UInt8](repeating: 0, count: 9 * 8)
        let drawn: Bool = gray.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 9, height: 8, bitsPerComponent: 8,
                                          bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(thumb, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard drawn else { return nil }

        var hash: UInt64 = 0
        for row in 0..<8 {
            for col in 0..<8 {
                hash <<= 1
                if gray[row * 9 + col] < gray[row * 9 + col + 1] { hash |= 1 }
            }
        }
        return (hash, width * height)
    }

    static func find(in root: URL, maxDistance: Int, cancel: CancelFlag, cache: PhotoHashCache = PhotoHashCache(),
                     progress: @escaping @Sendable (String) -> Void) -> [PhotoGroup] {
        progress(String(localized: "Looking for photos…"))
        let all = FileCollector.collect(in: root, minSize: minPhotoSize, cancel: cancel) { n in
            progress(String(localized: "Looking for photos… \(n.formatted()) items"))
        }
        return find(among: all, maxDistance: maxDistance, cancel: cancel, cache: cache, progress: progress)
    }

    /// Smallest file considered a photo; smaller images are icons and thumbnails.
    static let minPhotoSize: Int64 = 20_000

    /// Groups look-alike photos among the given files (other kinds of files are ignored).
    static func find(among all: [FoundFile], maxDistance: Int, cancel: CancelFlag,
                     cache: PhotoHashCache = PhotoHashCache(),
                     progress: @escaping @Sendable (String) -> Void) -> [PhotoGroup] {
        let files = FileCollector.droppingHardLinks(all).filter { extensions.contains($0.url.pathExtension.lowercased()) }

        progress(String(localized: "Comparing \(files.count.formatted()) photos…"))
        var photos = [PhotoInfo?](repeating: nil, count: files.count)
        let lock = NSLock()
        let done = ProgressCounter()
        let total = files.count
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            if cancel.isCancelled { return }
            let file = files[i]
            let result: (hash: UInt64, pixels: Int)
            if let cached = cache.lookup(file) {
                result = cached
            } else {
                guard let computed = dHash(file.url) else { return }
                cache.store(file, hash: computed.hash, pixels: computed.pixels)
                result = computed
            }
            let info = PhotoInfo(url: file.url, size: file.size, modified: file.modified,
                                 pixels: result.pixels, hash: result.hash)
            lock.lock(); photos[i] = info; lock.unlock()
            let n = done.increment()
            if n % 500 == 0 { progress(String(localized: "Comparing photos… \(n.formatted()) of \(total.formatted())")) }
        }
        cache.save(seen: Set(files.map(\.url.path)))
        let list = photos.compactMap { $0 }.filter { $0.hash != 0 && $0.hash != UInt64.max }
        guard !cancel.isCancelled else { return [] }
        return group(list, maxDistance: maxDistance, cancel: cancel)
    }

    /// Puts photos whose hashes are at most `maxDistance` bits apart in the same group (transitively).
    static func group(_ list: [PhotoInfo], maxDistance: Int, cancel: CancelFlag) -> [PhotoGroup] {
        var tree = HammingTree()
        for (i, photo) in list.enumerated() { tree.insert(photo.hash, id: i) }

        // Union-find over every pair that is close enough.
        var parent = Array(0..<list.count)
        func findRoot(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for i in 0..<list.count {
            if cancel.isCancelled { return [] }
            for j in tree.query(list[i].hash, within: maxDistance) where j > i {
                let a = findRoot(i), b = findRoot(j)
                if a != b { parent[b] = a }
            }
        }
        var buckets: [Int: [PhotoInfo]] = [:]
        for i in 0..<list.count { buckets[findRoot(i), default: []].append(list[i]) }

        return buckets.values.filter { $0.count > 1 }.map { members in
            // Best first: most pixels, then biggest file, then newest.
            PhotoGroup(photos: members.sorted {
                ($0.pixels, $0.size, $0.modified) > ($1.pixels, $1.size, $1.modified)
            })
        }
        .sorted { $0.reclaimable > $1.reclaimable }
    }
}

@MainActor
final class SimilarPhotosViewModel: ObservableObject {
    /// How different two photos may be (in hash bits) to count as similar.
    struct Strictness: Hashable {
        let label: String
        let distance: Int
    }
    static let strictness = [Strictness(label: "Nearly identical", distance: 3),
                             Strictness(label: "Similar", distance: 6),
                             Strictness(label: "Loosely similar", distance: 10)]

    @Published var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
    @Published var maxDistance = 6
    @Published var groups: [PhotoGroup] = []
    @Published var selection = Set<URL>()
    @Published var isScanning = false
    @Published var hasScanned = false
    @Published var status = ""
    @Published var message: String?
    /// When the file list came from an earlier scan instead of a fresh one.
    @Published var reusedFrom: Date?

    private var flag: CancelFlag?

    init() {
        _ = NotificationCenter.default.addObserver(forName: .hoardlessDidTrash, object: nil, queue: .main) { [weak self] note in
            let urls = Set(note.userInfo?[Trash.movedURLsKey] as? [URL] ?? [])
            Task { @MainActor in self?.forget(urls) }
        }
    }

    private func forget(_ moved: Set<URL>) {
        guard !moved.isEmpty else { return }
        groups = groups.compactMap { group in
            var g = group
            g.photos.removeAll { moved.contains($0.url) }
            return g.photos.count > 1 ? g : nil
        }
        selection.subtract(moved)
    }

    /// Adds the selected photos to the basket, always leaving at least one photo of each group out of it.
    func addSelectionToBasket() {
        let basket = CleanupBasket.shared
        var picked: [(url: URL, size: Int64)] = []
        var keptBack = 0
        for group in groups {
            let inBasket = group.photos.filter { basket.contains($0.url) }.count
            var room = max(group.photos.count - 1 - inBasket, 0)
            for photo in group.photos where selection.contains(photo.url) && !basket.contains(photo.url) {
                if room > 0 {
                    picked.append((photo.url, photo.size))
                    room -= 1
                } else {
                    keptBack += 1
                }
            }
        }
        basket.add(picked, source: "Similar Photos")
        message = String(localized: "Added \(picked.count) photo(s) to the basket.")
            + (keptBack > 0 ? " " + String(localized: "Kept \(keptBack) out so one photo of every group stays.") : "")
    }

    var selectedSize: Int64 {
        groups.flatMap(\.photos).filter { selection.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    /// Searches `folder`. Unless `fresh` is set, a recent scan from any screen is reused.
    func scan(fresh: Bool = false) {
        flag?.cancel()
        let flag = CancelFlag()
        self.flag = flag
        isScanning = true
        message = nil
        selection = []
        status = String(localized: "Looking for photos…")
        let folder = self.folder
        let distance = maxDistance
        let box = WeakBox(self)
        let report: @Sendable (String) -> Void = { text in
            Task { @MainActor in box.value?.status = text }
        }
        Task {
            guard let listed = await IndexedFiles.files(in: folder, minSize: SimilarPhotoFinder.minPhotoSize, fresh: fresh,
                                                        cancel: flag,
                                                        progress: { n in report(String(localized: "Looking for photos… \(n.formatted()) items")) }),
                  !flag.isCancelled else { return }
            let all = listed.files
            let found = await Task.detached(priority: .userInitiated) {
                SimilarPhotoFinder.find(among: all, maxDistance: distance, cancel: flag, progress: report)
            }.value
            guard !flag.isCancelled else { return }
            self.groups = found
            self.reusedFrom = listed.reusedFrom
            self.isScanning = false
            self.hasScanned = true
        }
    }

    func stop() {
        flag?.cancel()
        isScanning = false
    }

    /// Selects every photo except the best one of each group.
    private var allButBest: Set<URL> { Set(groups.flatMap { $0.photos.dropFirst().map(\.url) }) }

    /// True when exactly "all but best" is selected, so the button offers to clear it.
    var isAllButBestSelected: Bool { !selection.isEmpty && selection == allButBest }

    /// Selects every photo except the best one of each group, or clears the selection when that's already selected.
    func toggleAllButBest() {
        selection = isAllButBestSelected ? [] : allButBest
    }

    func isAllButBestSelected(in group: PhotoGroup) -> Bool {
        let rest = Set(group.photos.dropFirst().map(\.url))
        return !rest.isEmpty && rest.isSubset(of: selection) && !selection.contains(group.photos[0].url)
    }

    /// Same as `toggleAllButBest`, for one group only.
    func toggleAllButBest(in group: PhotoGroup) {
        let all = Set(group.photos.map(\.url))
        let wasSelected = isAllButBestSelected(in: group)
        selection.subtract(all)
        if !wasSelected { selection.formUnion(group.photos.dropFirst().map(\.url)) }
    }

    func toggle(_ url: URL) {
        if selection.contains(url) { selection.remove(url) } else { selection.insert(url) }
    }

    func trashSelected() {
        var allowed: [URL] = []
        for group in groups {
            let chosen = group.photos.filter { selection.contains($0.url) }.map(\.url)
            // Always keep at least one photo of each group.
            allowed += chosen.count == group.photos.count ? Array(chosen.dropFirst()) : chosen
        }
        let sizes = Dictionary(groups.flatMap(\.photos).map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
        let result = Trash.move(allowed, sizes: sizes, reason: "Similar Photos")
        let moved = Set(result.moved)
        groups = groups.compactMap { group in
            var g = group
            g.photos.removeAll { moved.contains($0.url) }
            return g.photos.count > 1 ? g : nil
        }
        selection.subtract(moved)
        message = String(localized: "Moved \(result.moved.count) photo(s) to the Trash.")
            + (result.failed.isEmpty ? "" : " " + String(localized: "\(result.failed.count) could not be moved."))
    }
}

/// Thumbnail loaded in the background.
struct Thumbnail: View {
    let url: URL
    var side: CGFloat = 150
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task(id: url) {
            let url = self.url
            let side = self.side
            let cg = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: side * 2,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            if let cg { image = NSImage(cgImage: cg, size: .zero) }
        }
    }
}

struct SimilarPhotosView: View {
    @ObservedObject var model: SimilarPhotosViewModel
    @State private var confirm = false
    @State private var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            FolderScanHeader(folder: model.folder, isScanning: model.isScanning, reusedFrom: model.reusedFrom,
                             onChange: { model.folder = $0; model.scan() },
                             onScan: { model.scan(fresh: true) }, onStop: { model.stop() })
            HStack {
                Picker("Match", selection: $model.maxDistance) {
                    ForEach(SimilarPhotosViewModel.strictness, id: \.distance) { Text(LocalizedStringKey($0.label)).tag($0.distance) }
                }
                .pickerStyle(.segmented)
                .frame(width: 380)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            Divider()
            content
            Divider()
            bottomBar
        }
        .navigationTitle("Similar Photos")
        .quickLookPreview($preview)
        .confirmationDialog("Move \(model.selection.count) photo(s) (\(formatBytes(model.selectedSize))) to the Trash?",
                            isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) { model.trashSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("At least one photo of every group is always kept.")
        }
    }

    @ViewBuilder private var content: some View {
        if model.isScanning {
            VStack(spacing: 8) {
                ProgressView().controlSize(.large).tint(SidebarSection.photos.color)
                Text(model.status).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !model.hasScanned {
            EmptyState(section: .photos, title: "Find look-alike photos",
                       message: "Bursts, edited copies, resized versions and repeated screenshots. Photos inside the Photos app library are not touched.") {
                Button("Scan Pictures") { model.scan() }.buttonStyle(.gradient(.photos))
            }
        } else if model.groups.isEmpty {
            EmptyState(section: .photos, title: "No similar photos found",
                       message: "Try \"Loosely similar\" or another folder.") { EmptyView() }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(model.groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(group.photos.count) similar photos").font(.headline)
                                Spacer()
                                Button(model.isAllButBestSelected(in: group) ? LocalizedStringKey("Deselect") : LocalizedStringKey("Keep Best Only")) {
                                    model.toggleAllButBest(in: group)
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                                .help("Select every photo of this group except the best one, or clear them again.")
                                Pill(text: String(localized: "\(formatBytes(group.reclaimable)) reclaimable"), color: SidebarSection.photos.color)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(group.photos.indices, id: \.self) { index in
                                        photoCard(group.photos[index], best: index == 0)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(SidebarSection.photos.colors[0].opacity(0.1)))
                    }
                }
                .padding(14)
            }
        }
    }

    private func photoCard(_ photo: PhotoInfo, best: Bool) -> some View {
        let selected = model.selection.contains(photo.url)
        return VStack(alignment: .leading, spacing: 4) {
            Thumbnail(url: photo.url)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? Color.red : (best ? SidebarSection.photos.color : .clear), lineWidth: 3)
                )
                .overlay(alignment: .topTrailing) {
                    Image(systemName: selected ? "trash.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(selected ? Color.red : Color.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
                .overlay(alignment: .bottomLeading) {
                    if best {
                        Text("Best").font(.caption.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(SidebarSection.photos.gradient))
                            .padding(6)
                    }
                }
                .onTapGesture { model.toggle(photo.url) }
                .contextMenu {
                    Button("Open") { NSWorkspace.shared.open(photo.url) }
                    Button("Quick Look") { preview = photo.url }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([photo.url]) }
                }
            Text(photo.name).font(.caption).lineLimit(1).truncationMode(.middle)
            Text("\(formatBytes(photo.size)) · \(photo.modified.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: 150)
        .help(photo.folder)
    }

    private var bottomBar: some View {
        HStack {
            if let message = model.message {
                Label(message, systemImage: "checkmark.circle").lineLimit(1)
            } else if model.hasScanned && !model.isScanning {
                Text("\(model.groups.count) groups. Click a photo to mark it for the Trash.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(model.isAllButBestSelected ? LocalizedStringKey("Deselect All") : LocalizedStringKey("Select All but Best")) { model.toggleAllButBest() }
                .disabled(model.groups.isEmpty || model.isScanning)
            AddToBasketButton(count: model.selection.count) { model.addSelectionToBasket() }
            Button("Move to Trash…", role: .destructive) { confirm = true }
                .buttonStyle(.trash)
                .disabled(model.selection.isEmpty || model.isScanning)
        }
        .padding(10)
    }
}
