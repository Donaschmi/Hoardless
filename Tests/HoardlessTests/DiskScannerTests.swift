import XCTest
@testable import Hoardless

final class DiskScannerTests: XCTestCase {
    private func scan(_ folder: TempFolder) -> FileNode {
        DiskScanner(onProgress: { _, _ in }).scan(folder.url)
    }

    private func child(_ node: FileNode, _ name: String) throws -> FileNode {
        try XCTUnwrap(node.children.first { $0.name == name }, "no \(name) in \(node.name)")
    }

    func testFolderSizesAddUp() throws {
        let folder = try TempFolder()
        try folder.file("a.bin", bytes: 100_000)
        try folder.file("sub/b.bin", bytes: 300_000)
        try folder.file("sub/deeper/c.bin", bytes: 50_000)

        let root = scan(folder)
        let sub = try child(root, "sub")
        XCTAssertEqual(root.size, root.children.reduce(0) { $0 + $1.size })
        XCTAssertEqual(sub.size, sub.children.reduce(0) { $0 + $1.size })
        XCTAssertGreaterThanOrEqual(try child(sub, "b.bin").size, 300_000)
        // Biggest first.
        XCTAssertEqual(root.children.first?.name, "sub")
    }

    func testHardLinksAreCountedOnce() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 400_000)
        try folder.hardLink("other/link.bin", to: a)

        let root = scan(folder)
        let first = try child(root, "a.bin")
        let link = try child(try child(root, "other"), "link.bin")
        XCTAssertTrue(first.sharesStorage)
        XCTAssertTrue(link.sharesStorage)
        XCTAssertEqual(first.size + link.size, max(first.size, link.size), "one of them must count as 0")
        XCTAssertEqual(root.size, max(first.size, link.size))
    }

    func testClonesAreCountedOnce() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 400_000)
        try folder.clone("clone.bin", of: a)

        let root = scan(folder)
        let first = try child(root, "a.bin")
        let clone = try child(root, "clone.bin")
        XCTAssertTrue(clone.sharesStorage)
        XCTAssertEqual(root.size, max(first.size, clone.size))
    }

    func testRemovingANodeUpdatesEveryAncestor() throws {
        let folder = try TempFolder()
        try folder.file("keep.bin", bytes: 100_000)
        try folder.file("sub/deeper/gone.bin", bytes: 200_000)

        let root = scan(folder)
        let sub = try child(root, "sub")
        let deeper = try child(sub, "deeper")
        let gone = try child(deeper, "gone.bin")
        let before = root.size

        gone.removeFromTree()
        XCTAssertEqual(deeper.size, 0)
        XCTAssertEqual(sub.size, 0)
        XCTAssertEqual(root.size, before - gone.size)
        XCTAssertNil(gone.parent)
        XCTAssertTrue(deeper.children.isEmpty)
    }

    func testSymlinksAreNotFollowed() throws {
        let folder = try TempFolder()
        let big = try folder.file("big.bin", bytes: 500_000)
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("alias"), withDestinationURL: big)
        let root = scan(folder)
        XCTAssertNil(root.children.first { $0.name == "alias" })
        XCTAssertEqual(root.size, try child(root, "big.bin").size)
    }
}
