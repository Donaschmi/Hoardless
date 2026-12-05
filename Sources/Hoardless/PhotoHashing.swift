import Foundation

/// Finds 64-bit hashes within a Hamming distance quickly (a BK-tree).
/// Comparing every photo with every other one grows with the square of the count;
/// the tree only visits branches that can still hold a close enough hash.
struct HammingTree {
    private struct Node {
        let hash: UInt64
        var ids: [Int]
        /// Child node index per distance from this node's hash (1...64).
        var children: [Int: Int] = [:]
    }

    private var nodes: [Node] = []

    var isEmpty: Bool { nodes.isEmpty }

    mutating func insert(_ hash: UInt64, id: Int) {
        guard !nodes.isEmpty else {
            nodes.append(Node(hash: hash, ids: [id]))
            return
        }
        var index = 0
        while true {
            let distance = (nodes[index].hash ^ hash).nonzeroBitCount
            if distance == 0 {
                nodes[index].ids.append(id)
                return
            }
            if let next = nodes[index].children[distance] {
                index = next
            } else {
                nodes.append(Node(hash: hash, ids: [id]))
                nodes[index].children[distance] = nodes.count - 1
                return
            }
        }
    }

    /// Ids of every hash at most `maxDistance` bits away from `hash`.
    func query(_ hash: UInt64, within maxDistance: Int) -> [Int] {
        guard !nodes.isEmpty else { return [] }
        var found: [Int] = []
        var stack = [0]
        while let index = stack.popLast() {
            let node = nodes[index]
            let distance = (node.hash ^ hash).nonzeroBitCount
            if distance <= maxDistance { found.append(contentsOf: node.ids) }
            // Triangle inequality: only children at distance d with |d - distance| <= maxDistance can match.
            let low = max(1, distance - maxDistance)
            let high = min(64, distance + maxDistance)
            if low <= high {
                for (childDistance, child) in node.children where childDistance >= low && childDistance <= high {
                    stack.append(child)
                }
            }
        }
        return found
    }
}

/// Remembers photo hashes between scans, keyed by path and checked against size and modification date,
/// so a second scan only hashes new or changed photos. Stored in ~/Library/Caches.
final class PhotoHashCache: @unchecked Sendable {
    struct Entry: Codable {
        let size: Int64
        let modified: Double
        let hash: UInt64
        let pixels: Int
    }

    private let lock = NSLock()
    private var entries: [String: Entry]
    private var changed = false
    let fileURL: URL?

    /// Loads the cache from `fileURL` (nil keeps it in memory only).
    init(fileURL: URL? = PhotoHashCache.defaultURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    static var defaultURL: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let id = Bundle.main.bundleIdentifier ?? "Hoardless"
        return caches.appendingPathComponent(id, isDirectory: true).appendingPathComponent("photo-hashes.json")
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return entries.count
    }

    func lookup(_ file: FoundFile) -> (hash: UInt64, pixels: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[file.url.path], entry.size == file.size,
              entry.modified == file.modified.timeIntervalSince1970 else { return nil }
        return (entry.hash, entry.pixels)
    }

    func store(_ file: FoundFile, hash: UInt64, pixels: Int) {
        lock.lock(); defer { lock.unlock() }
        entries[file.url.path] = Entry(size: file.size, modified: file.modified.timeIntervalSince1970,
                                       hash: hash, pixels: pixels)
        changed = true
    }

    /// Writes the cache back if it changed. Entries not seen in this scan are dropped when their file is gone.
    func save(seen: Set<String>) {
        lock.lock()
        for path in entries.keys where !seen.contains(path) && !FileManager.default.fileExists(atPath: path) {
            entries[path] = nil
            changed = true
        }
        let snapshot = changed ? entries : nil
        changed = false
        lock.unlock()

        guard let snapshot, let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
