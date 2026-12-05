import Foundation

/// Thread-safe flag used to stop work running on GCD threads, where Task.isCancelled is not visible.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

/// Thread-safe counter for progress reporting.
final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// Adds one and returns the new value.
    func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
}

/// Walks a folder recursively and builds a FileNode tree with sizes, dates and sharing info.
/// A small pool of workers takes folders from a shared stack, so one huge folder (like ~/Library)
/// is spread over every core instead of ending up on one. Folders are read in bulk with
/// `getattrlistbulk`, which returns every entry's attributes in a few system calls.
/// Runs synchronously; call it from a background task and use `cancel()` to stop it.
final class DiskScanner: @unchecked Sendable {
    private let onProgress: @Sendable (Int, String) -> Void
    /// Called with items directly inside the scanned folder once their size is final, for live results.
    private let onTopLevelItems: (@Sendable ([FileNode]) -> Void)?
    private let counter = ProgressCounter()
    private let flag: CancelFlag
    /// Hard links and clones are counted once, in whichever path is found first.
    private let shared = SharedStorageTracker()
    /// Folders from Settings › Never Scan.
    private let exclusions = Exclusions.current()
    private var rootDevice: Int32 = 0
    private var root: FileNode?

    private let condition = NSCondition()
    private var stack: [FileNode] = []
    private var active = 0
    private let pendingLock = NSLock()

    init(cancel: CancelFlag = CancelFlag(),
         onProgress: @escaping @Sendable (Int, String) -> Void,
         onTopLevelItems: (@Sendable ([FileNode]) -> Void)? = nil) {
        self.flag = cancel
        self.onProgress = onProgress
        self.onTopLevelItems = onTopLevelItems
    }

    func cancel() {
        flag.cancel()
        condition.lock(); condition.broadcast(); condition.unlock()
    }
    var isCancelled: Bool { flag.isCancelled }

    func scan(_ url: URL) -> FileNode {
        var st = stat()
        if lstat(url.path, &st) == 0 { rootDevice = st.st_dev }
        let root = FileNode(url: url, isDirectory: true)
        self.root = root
        stack = [root]
        active = 0

        let workers = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 12))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in work() }

        onProgress(counter.value, url.path)
        self.root = nil
        return root
    }

    // MARK: Workers

    private func work() {
        while true {
            condition.lock()
            while stack.isEmpty && active > 0 && !flag.isCancelled {
                condition.wait()
            }
            if stack.isEmpty || flag.isCancelled {
                condition.broadcast()
                condition.unlock()
                return
            }
            let folder = stack.removeLast()
            active += 1
            condition.unlock()

            let subfolders = list(folder)

            condition.lock()
            active -= 1
            stack.append(contentsOf: subfolders)
            condition.broadcast()
            condition.unlock()

            if subfolders.isEmpty { finish(folder) }
        }
    }

    /// Reads one folder, fills in its children and returns the subfolders still to scan.
    private func list(_ node: FileNode) -> [FileNode] {
        if flag.isCancelled { return [] }
        guard let entries = DirectoryReader.read(node.url) else {
            node.isUnreadable = true
            return []
        }

        var files: [FileNode] = []
        var folders: [FileNode] = []
        files.reserveCapacity(entries.count)

        for entry in entries {
            if entry.kind == .symlink { continue } // never follow links
            let n = counter.increment()
            if n % 2000 == 0 { onProgress(n, node.url.path + "/" + entry.name) }

            if entry.kind == .directory {
                // Stay on the same disk: skip other mounted volumes (e.g. /Volumes/*).
                if rootDevice != 0 && entry.device != 0 && entry.device != rootDevice { continue }
                let url = node.url.appendingPathComponent(entry.name, isDirectory: true)
                if exclusions.contains(path: url.path) { continue }
                let child = FileNode(url: url, name: entry.name, isDirectory: true, size: 0, allocated: 0)
                child.modified = entry.modified
                child.accessed = entry.accessed
                if !(entry.name as NSString).pathExtension.isEmpty {
                    child.isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
                }
                child.parent = node
                folders.append(child)
            } else {
                var size = entry.allocated
                if let key = entry.storage.key, !shared.claim(key) {
                    size = 0 // already counted through another path
                }
                let url = node.url.appendingPathComponent(entry.name, isDirectory: false)
                let child = FileNode(url: url, name: entry.name, isDirectory: false, size: size, allocated: entry.allocated)
                child.modified = entry.modified
                child.accessed = entry.accessed
                child.storage = entry.storage
                child.sharesStorage = entry.storage.isShared
                child.parent = node
                files.append(child)
            }
        }

        node.children = files + folders
        node.pendingFolders = folders.count
        if node === root, let onTopLevelItems, !files.isEmpty {
            onTopLevelItems(files)
        }
        return folders
    }

    /// Totals a folder whose subfolders are all done, then walks up while that completes the parent too.
    private func finish(_ folder: FileNode) {
        var node = folder
        while true {
            node.children.sort { $0.size > $1.size }
            node.size = node.children.reduce(0) { $0 + $1.size }
            guard let parent = node.parent else { return }
            if parent === root { onTopLevelItems?([node]) }

            pendingLock.lock()
            parent.pendingFolders -= 1
            let parentDone = parent.pendingFolders == 0
            pendingLock.unlock()
            guard parentDone else { return }
            node = parent
        }
    }
}

/// One entry of a folder, as read by `DirectoryReader`.
struct DirectoryEntry {
    enum Kind { case file, directory, symlink, other }

    let name: String
    let kind: Kind
    let device: Int32
    let modified: Date
    let accessed: Date
    /// Allocated size of all forks. 0 for folders.
    let allocated: Int64
    let storage: StorageInfo
}

/// Lists a folder with every entry's attributes.
enum DirectoryReader {
    /// Returns nil when the folder can't be read.
    static func read(_ url: URL) -> [DirectoryEntry]? {
        if !bulkUnavailable.isCancelled {
            switch BulkReader.read(url.path) {
            case .entries(let entries): return entries
            case .unreadable: return nil
            case .unsupported: break // e.g. a file system without bulk attributes
            case .optionRejected: bulkUnavailable.cancel()
            }
        }
        return readWithFileManager(url)
    }

    /// Set once the kernel rejects the bulk options, so they aren't tried for every folder.
    private static let bulkUnavailable = CancelFlag()

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .contentModificationDateKey, .contentAccessDateKey,
    ] + StorageInfo.resourceKeys

    /// Slower path through FileManager, used when bulk reading isn't available.
    static func readWithFileManager(_ url: URL) -> [DirectoryEntry]? {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [])
        else { return nil }
        var entries: [DirectoryEntry] = []
        entries.reserveCapacity(urls.count)
        for entry in urls {
            guard let v = try? entry.resourceValues(forKeys: Set(keys)) else { continue }
            let kind: DirectoryEntry.Kind
            if v.isSymbolicLink == true { kind = .symlink }
            else if v.isDirectory == true { kind = .directory }
            else if v.isRegularFile == true { kind = .file }
            else { kind = .other }
            let storage = kind == .file ? StorageInfo.read(entry, values: v) : StorageInfo()
            entries.append(DirectoryEntry(
                name: entry.lastPathComponent, kind: kind,
                device: kind == .directory ? deviceOf(entry) : 0,
                modified: v.contentModificationDate ?? .distantPast,
                accessed: v.contentAccessDate ?? .distantPast,
                allocated: kind == .directory ? 0 : Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0),
                storage: storage))
        }
        return entries
    }

    private static func deviceOf(_ url: URL) -> Int32 {
        var st = stat()
        return lstat(url.path, &st) == 0 ? st.st_dev : 0
    }
}

/// Reads folders with `getattrlistbulk`. Values come from <sys/attr.h>.
enum BulkReader {
    enum Result {
        case entries([DirectoryEntry])
        case unreadable
        case unsupported
        case optionRejected
    }

    private static let cmnName: UInt32 = 0x0000_0001
    private static let cmnDevID: UInt32 = 0x0000_0002
    private static let cmnObjType: UInt32 = 0x0000_0008
    private static let cmnModTime: UInt32 = 0x0000_0400
    private static let cmnAccTime: UInt32 = 0x0000_1000
    private static let cmnFileID: UInt32 = 0x0200_0000
    private static let cmnError: UInt32 = 0x2000_0000
    private static let cmnReturnedAttrs: UInt32 = 0x8000_0000
    private static let fileLinkCount: UInt32 = 0x0000_0001
    private static let fileAllocSize: UInt32 = 0x0000_0004
    private static let cmnextCloneID: UInt32 = 0x0000_0100
    private static let cmnextExtFlags: UInt32 = 0x0000_0200
    /// FSOPT_ATTR_CMN_EXTENDED: `forkattr` holds extended common attributes.
    private static let optionCommonExtended: UInt64 = 0x0000_0020
    /// EF_MAY_SHARE_BLOCKS in ATTR_CMNEXT_EXT_FLAGS: the file may share data with a clone.
    private static let mayShareBlocks: UInt64 = 0x1
    private static let typeRegular: UInt32 = 1   // VREG
    private static let typeDirectory: UInt32 = 2 // VDIR
    private static let typeLink: UInt32 = 5      // VLNK

    private static let bufferSize = 256 * 1024

    static func read(_ path: String) -> Result {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else {
            return errno == EACCES || errno == EPERM || errno == ENOENT || errno == ENOTDIR ? .unreadable : .unsupported
        }
        defer { close(fd) }

        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = cmnReturnedAttrs | cmnName | cmnDevID | cmnObjType | cmnModTime | cmnAccTime | cmnFileID | cmnError
        request.fileattr = fileLinkCount | fileAllocSize
        request.forkattr = cmnextCloneID | cmnextExtFlags

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }

        var entries: [DirectoryEntry] = []
        while true {
            let count = getattrlistbulk(fd, &request, buffer, bufferSize, optionCommonExtended)
            if count < 0 {
                let code = errno
                if code == EINVAL { return .optionRejected }
                if code == EACCES || code == EPERM { return .unreadable }
                return entries.isEmpty ? .unsupported : .entries(entries)
            }
            if count == 0 { break }

            var entryStart = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(entryStart.loadUnaligned(as: UInt32.self))
                if let entry = parse(entryStart + 4) { entries.append(entry) }
                entryStart += length
            }
        }
        return .entries(entries)
    }

    /// Reads the attributes of one entry, in the order the kernel packs them.
    private static func parse(_ start: UnsafeRawPointer) -> DirectoryEntry? {
        var field = start
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size

        var name = ""
        var device: Int32 = 0
        var type: UInt32 = 0
        var modified = Date.distantPast
        var accessed = Date.distantPast
        var inode: UInt64 = 0
        var error: UInt32 = 0
        var linkCount: UInt32 = 1
        var allocated: Int64 = 0
        var cloneID: UInt64 = 0
        var extFlags: UInt64 = 0

        if returned.commonattr & cmnName != 0 {
            let reference = field.loadUnaligned(as: attrreference_t.self)
            let namePointer = (field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
            name = String(cString: namePointer)
            field += MemoryLayout<attrreference_t>.size
        }
        if returned.commonattr & cmnDevID != 0 {
            device = field.loadUnaligned(as: Int32.self)
            field += MemoryLayout<dev_t>.size
        }
        if returned.commonattr & cmnObjType != 0 {
            type = field.loadUnaligned(as: UInt32.self)
            field += MemoryLayout<fsobj_type_t>.size
        }
        if returned.commonattr & cmnModTime != 0 {
            modified = date(field.loadUnaligned(as: timespec.self))
            field += MemoryLayout<timespec>.size
        }
        if returned.commonattr & cmnAccTime != 0 {
            accessed = date(field.loadUnaligned(as: timespec.self))
            field += MemoryLayout<timespec>.size
        }
        if returned.commonattr & cmnFileID != 0 {
            inode = field.loadUnaligned(as: UInt64.self)
            field += MemoryLayout<UInt64>.size
        }
        if returned.commonattr & cmnError != 0 {
            error = field.loadUnaligned(as: UInt32.self)
            field += MemoryLayout<UInt32>.size
        }
        if returned.fileattr & fileLinkCount != 0 {
            linkCount = field.loadUnaligned(as: UInt32.self)
            field += MemoryLayout<UInt32>.size
        }
        if returned.fileattr & fileAllocSize != 0 {
            allocated = field.loadUnaligned(as: Int64.self)
            field += MemoryLayout<off_t>.size
        }
        if returned.forkattr & cmnextCloneID != 0 {
            cloneID = field.loadUnaligned(as: UInt64.self)
            field += MemoryLayout<UInt64>.size
        }
        if returned.forkattr & cmnextExtFlags != 0 {
            extFlags = field.loadUnaligned(as: UInt64.self)
            field += MemoryLayout<UInt64>.size
        }

        guard error == 0, !name.isEmpty else { return nil }
        let kind: DirectoryEntry.Kind
        switch type {
        case typeRegular: kind = .file
        case typeDirectory: kind = .directory
        case typeLink: kind = .symlink
        default: kind = .other
        }

        var storage = StorageInfo()
        if kind == .file {
            storage.device = UInt64(bitPattern: Int64(device))
            storage.inode = inode
            storage.linkCount = Int(linkCount)
            if extFlags & mayShareBlocks != 0, cloneID != 0 {
                storage.contentID = Int64(bitPattern: cloneID)
            }
        }
        return DirectoryEntry(name: name, kind: kind, device: device, modified: modified, accessed: accessed,
                              allocated: kind == .directory ? 0 : allocated, storage: storage)
    }

    private static func date(_ time: timespec) -> Date {
        if time.tv_sec == 0 && time.tv_nsec == 0 { return .distantPast }
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
    }
}

/// Total on-disk size of a file or folder.
func allocatedSize(of url: URL, cancel: CancelFlag? = nil) -> Int64 {
    let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
    guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
    if values.isDirectory != true {
        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }
    guard let enumerator = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
    else { return 0 }
    var total: Int64 = 0
    for case let file as URL in enumerator {
        if cancel?.isCancelled == true || Task.isCancelled { break }
        guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
        total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
    }
    return total
}

/// Holds a weak reference that can be handed to background progress callbacks.
final class WeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T) { self.value = value }
}
