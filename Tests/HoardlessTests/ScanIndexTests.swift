import XCTest
@testable import Hoardless

final class BulkReaderTests: XCTestCase {
    func testBulkReadingMatchesFileManager() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 123_456)
        try folder.file("sub/b.bin", bytes: 10)
        try folder.hardLink("link.bin", to: a)
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("alias"), withDestinationURL: a)

        guard case .entries(let bulk) = BulkReader.read(folder.url.path) else {
            return XCTFail("getattrlistbulk should work on the test volume")
        }
        let slow = try XCTUnwrap(DirectoryReader.readWithFileManager(folder.url))
        XCTAssertEqual(Set(bulk.map(\.name)), ["a.bin", "sub", "link.bin", "alias"])
        XCTAssertEqual(Set(bulk.map(\.name)), Set(slow.map(\.name)))

        for entry in bulk {
            let other = try XCTUnwrap(slow.first { $0.name == entry.name })
            XCTAssertEqual(entry.kind, other.kind, entry.name)
            if entry.kind != .symlink { XCTAssertEqual(entry.allocated, other.allocated, entry.name) }
            XCTAssertEqual(entry.storage.linkCount, other.storage.linkCount, entry.name)
            XCTAssertEqual(entry.modified.timeIntervalSince1970, other.modified.timeIntervalSince1970, accuracy: 1, entry.name)
        }
        let file = try XCTUnwrap(bulk.first { $0.name == "a.bin" })
        XCTAssertEqual(file.kind, .file)
        XCTAssertEqual(file.storage.linkCount, 2)
        XCTAssertGreaterThanOrEqual(file.allocated, 123_456)
        XCTAssertEqual(bulk.first { $0.name == "sub" }?.kind, .directory)
        XCTAssertEqual(bulk.first { $0.name == "alias" }?.kind, .symlink)
    }

    func testBulkReadingSeesClones() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 100_000)
        try folder.clone("clone.bin", of: a)
        guard case .entries(let bulk) = BulkReader.read(folder.url.path) else { return XCTFail("bulk read failed") }
        let clone = try XCTUnwrap(bulk.first { $0.name == "clone.bin" })
        XCTAssertNotNil(clone.storage.contentID)
        XCTAssertEqual(bulk.first { $0.name == "a.bin" }?.storage.contentID, clone.storage.contentID)
    }

    func testMissingFolderIsUnreadable() {
        guard case .unreadable = BulkReader.read("/nonexistent-\(UUID().uuidString)") else {
            return XCTFail("expected unreadable")
        }
    }

    func testManyFilesNeedSeveralBulkCalls() throws {
        let folder = try TempFolder()
        for i in 0..<3000 { try folder.file("file-with-a-fairly-long-name-\(i).txt", bytes: 1) }
        guard case .entries(let bulk) = BulkReader.read(folder.url.path) else { return XCTFail("bulk read failed") }
        XCTAssertEqual(bulk.count, 3000)
    }
}

final class ScanIndexTests: XCTestCase {
    private func scan(_ url: URL) -> FileNode {
        DiskScanner(onProgress: { _, _ in }).scan(url)
    }

    func testFilesSkipPackageContents() throws {
        let folder = try TempFolder()
        try folder.file("big.mov", bytes: 300_000)
        try folder.file("Tool.app/Contents/MacOS/Tool", bytes: 300_000)
        try folder.file("small.txt", bytes: 10)

        let files = FileCollector.files(in: scan(folder.url), minSize: 100_000)
        XCTAssertEqual(files.map(\.name), ["big.mov"])
        XCTAssertGreaterThan(files[0].modified, Date().addingTimeInterval(-3600))
    }

    @MainActor
    func testReusesCoveringScanAndGraftsFreshSubfolders() throws {
        let folder = try TempFolder()
        try folder.file("a/one.bin", bytes: 100_000)
        try folder.file("b/two.bin", bytes: 100_000)
        let index = ScanIndex.shared
        index.invalidate()

        let root = scan(folder.url)
        index.store(root, graft: false)
        let a = try XCTUnwrap(index.node(for: folder.url.appendingPathComponent("a")))
        XCTAssertEqual(a.children.map(\.name), ["one.bin"])

        // A fresh scan of a subfolder replaces just that part of the tree.
        try folder.file("a/new.bin", bytes: 200_000)
        let before = root.size
        let fresh = scan(folder.url.appendingPathComponent("a"))
        index.store(fresh, graft: true)
        XCTAssertTrue(index.root === root)
        XCTAssertTrue(index.node(for: folder.url.appendingPathComponent("a")) === fresh)
        XCTAssertEqual(root.size, before + fresh.size - a.size)

        // Without grafting, the bigger scan is kept as is.
        let other = scan(folder.url.appendingPathComponent("b"))
        index.store(other, graft: false)
        XCTAssertFalse(index.node(for: folder.url.appendingPathComponent("b")) === other)

        // Trashed items leave the tree.
        let two = try XCTUnwrap(index.node(for: folder.url.appendingPathComponent("b/two.bin")))
        index.remove([two.url])
        XCTAssertNil(index.node(for: two.url))
        index.invalidate()
    }

    func testLiveResultsReportEveryTopLevelItemOnce() throws {
        let folder = try TempFolder()
        try folder.file("top.bin", bytes: 10_000)
        for i in 0..<5 { try folder.file("dir\(i)/deep/x.bin", bytes: 10_000 * (i + 1)) }

        let lock = NSLock()
        var reported: [String: Int64] = [:]
        let scanner = DiskScanner(onProgress: { _, _ in }, onTopLevelItems: { items in
            lock.lock(); for item in items { reported[item.name] = item.size }; lock.unlock()
        })
        let root = scanner.scan(folder.url)
        XCTAssertEqual(Set(reported.keys), Set(root.children.map(\.name)))
        for child in root.children {
            XCTAssertEqual(reported[child.name], child.size, "\(child.name) was reported before it was final")
        }
    }

    func testCancelStopsTheScan() throws {
        let folder = try TempFolder()
        for i in 0..<20 { try folder.file("d\(i)/f.bin", bytes: 10) }
        let flag = CancelFlag()
        flag.cancel()
        let scanner = DiskScanner(cancel: flag, onProgress: { _, _ in })
        _ = scanner.scan(folder.url)
        XCTAssertTrue(scanner.isCancelled)
    }
}
