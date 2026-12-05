import XCTest
@testable import Hoardless

final class DuplicateFinderTests: XCTestCase {
    private func find(in folder: TempFolder) -> [DuplicateGroup] {
        DuplicateFinder.find(in: folder.url, minSize: 1, cancel: CancelFlag()) { _ in }
    }

    func testFindsIdenticalFilesOnly() throws {
        let folder = try TempFolder()
        try folder.file("a.bin", bytes: 200_000, seed: 1)
        try folder.file("sub/b.bin", bytes: 200_000, seed: 1)
        // Same size and same first 64 KB, different further on.
        let c = try folder.file("c.bin", bytes: 200_000, seed: 1)
        let handle = try FileHandle(forWritingTo: c)
        try handle.seek(toOffset: 150_000)
        try handle.write(contentsOf: Data([0xFF, 0xFE, 0xFD]))
        try handle.close()
        try folder.file("d.bin", bytes: 150_000, seed: 1)

        let groups = find(in: folder)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].files.map(\.name)), ["a.bin", "b.bin"])
        XCTAssertEqual(groups[0].distinctCopies, 2)
        XCTAssertEqual(groups[0].wasted, groups[0].size)
    }

    func testHardLinksAreNotDuplicates() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 100_000)
        try folder.hardLink("link.bin", to: a)
        XCTAssertTrue(find(in: folder).isEmpty)
    }

    func testClonesAreNotDuplicates() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 100_000)
        try folder.clone("clone.bin", of: a)
        XCTAssertTrue(find(in: folder).isEmpty, "clones share their data, so removing one frees nothing")
    }

    func testClonesCountOnceInWastedSpace() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 100_000)
        try folder.clone("clone.bin", of: a)
        try folder.file("copy.bin", bytes: 100_000) // a real copy with the same content

        let groups = find(in: folder)
        XCTAssertEqual(groups.count, 1)
        let group = groups[0]
        XCTAssertEqual(group.files.count, 3)
        XCTAssertEqual(group.distinctCopies, 2)
        XCTAssertEqual(group.wasted, group.size)

        let clone = try XCTUnwrap(group.files.first { $0.name == "clone.bin" })
        let copy = try XCTUnwrap(group.files.first { $0.name == "copy.bin" })
        XCTAssertTrue(group.isClone(clone))
        XCTAssertFalse(group.isClone(copy))
        // Trashing just the clone frees nothing; trashing the real copy frees its size.
        XCTAssertEqual(group.freed(selecting: [clone.url]), 0)
        XCTAssertEqual(group.freed(selecting: [copy.url]), group.size)
        // Selecting everything still keeps one copy.
        XCTAssertEqual(group.freed(selecting: Set(group.files.map(\.url))), group.size)
    }

    func testContentHashMatchesForEqualFiles() throws {
        let folder = try TempFolder()
        let a = try folder.file("a.bin", bytes: 3_000_000, seed: 7)
        let b = try folder.file("b.bin", bytes: 3_000_000, seed: 7)
        let c = try folder.file("c.bin", bytes: 3_000_000, seed: 8)
        XCTAssertEqual(DuplicateFinder.contentHash(a, limit: nil), DuplicateFinder.contentHash(b, limit: nil))
        XCTAssertNotEqual(DuplicateFinder.contentHash(a, limit: nil), DuplicateFinder.contentHash(c, limit: nil))
        XCTAssertNil(DuplicateFinder.contentHash(folder.url.appendingPathComponent("missing"), limit: nil))
    }
}

final class DuplicateSelectionTests: XCTestCase {
    @MainActor
    func testAllButOldestTogglesGloballyAndPerGroup() throws {
        let folder = try TempFolder()
        try folder.file("a1.bin", bytes: 50_000, seed: 1)
        try folder.file("a2.bin", bytes: 50_000, seed: 1)
        try folder.file("a3.bin", bytes: 50_000, seed: 1)
        try folder.file("b1.bin", bytes: 60_000, seed: 2)
        try folder.file("b2.bin", bytes: 60_000, seed: 2)

        let model = DuplicatesViewModel()
        model.groups = DuplicateFinder.find(in: folder.url, minSize: 1, cancel: CancelFlag()) { _ in }
        XCTAssertEqual(model.groups.count, 2)

        model.toggleAllButOldest()
        XCTAssertEqual(model.selection.count, 3) // 2 of 3, 1 of 2
        XCTAssertTrue(model.isAllButOldestSelected)
        model.toggleAllButOldest()
        XCTAssertTrue(model.selection.isEmpty, "a second click clears the selection")

        let group = model.groups[0]
        model.toggleAllButOldest(in: group)
        XCTAssertEqual(model.selection, Set(group.files.dropFirst().map(\.url)))
        XCTAssertFalse(model.selection.contains(group.files[0].url))
        XCTAssertTrue(model.isAllButOldestSelected(in: group))
        XCTAssertFalse(model.isAllButOldestSelected(in: model.groups[1]))
        model.toggleAllButOldest(in: group)
        XCTAssertTrue(model.selection.isEmpty)
    }
}
