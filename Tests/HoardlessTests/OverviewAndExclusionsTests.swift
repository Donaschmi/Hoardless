import XCTest
@testable import Hoardless

final class ExclusionsTests: XCTestCase {
    private var saved: [String] = []

    override func setUp() {
        saved = Exclusions.paths
    }

    override func tearDown() {
        Exclusions.paths = saved
    }

    func testMatchesFolderAndInsideOnly() {
        let set = ExclusionSet(paths: ["/Users/me/Projects/keep"])
        XCTAssertTrue(set.contains(path: "/Users/me/Projects/keep"))
        XCTAssertTrue(set.contains(path: "/Users/me/Projects/keep/sub/file.txt"))
        XCTAssertFalse(set.contains(path: "/Users/me/Projects/keeper"))
        XCTAssertFalse(set.contains(path: "/Users/me/Projects"))
        XCTAssertTrue(set.contains(URL(fileURLWithPath: "/Users/me/Projects/keep/../keep/a")))
        XCTAssertFalse(ExclusionSet(paths: []).contains(path: "/anything"))
    }

    func testScannerAndCollectorSkipExcludedFolders() throws {
        let folder = try TempFolder()
        try folder.file("visible/a.bin", bytes: 200_000)
        try folder.file("hidden/b.bin", bytes: 200_000)
        Exclusions.paths = [folder.url.appendingPathComponent("hidden").path]

        let root = DiskScanner(onProgress: { _, _ in }).scan(folder.url)
        XCTAssertEqual(root.children.map(\.name), ["visible"])

        let collected = FileCollector.collect(in: folder.url, minSize: 1, cancel: CancelFlag()) { _ in }
        XCTAssertEqual(collected.map(\.name), ["a.bin"])
    }
}

final class OverviewTests: XCTestCase {
    func testParsesSnapshotList() {
        let output = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-05-101010.local
          com.apple.TimeMachine.2026-12-05-111111.local

        """
        XCTAssertEqual(StorageOverviewModel.parseSnapshots(output), [
            "com.apple.TimeMachine.2026-12-05-101010.local",
            "com.apple.TimeMachine.2026-12-05-111111.local",
        ])
        XCTAssertTrue(StorageOverviewModel.parseSnapshots("Snapshots for disk /:\n").isEmpty)
    }

    func testMarkEmptyUpdatesTheWholeBranch() throws {
        let folder = try TempFolder()
        try folder.file("cloud/a.bin", bytes: 100_000)
        try folder.file("cloud/deep/b.bin", bytes: 100_000)
        try folder.file("local.bin", bytes: 100_000)
        let root = DiskScanner(onProgress: { _, _ in }).scan(folder.url)
        let cloud = try XCTUnwrap(root.children.first { $0.name == "cloud" })
        let local = try XCTUnwrap(root.children.first { $0.name == "local.bin" })

        cloud.markEmpty()
        XCTAssertEqual(cloud.size, 0)
        XCTAssertTrue(cloud.children.allSatisfy { $0.size == 0 })
        XCTAssertEqual(root.size, local.size)
    }

    func testLocalFilesAreNotICloudFiles() throws {
        let folder = try TempFolder()
        let file = try folder.file("a.txt", bytes: 10)
        XCTAssertFalse(ICloudFiles.canRemoveDownload(file))
    }
}
