import XCTest
@testable import Hoardless

final class UpdateCheckerTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("0.4.0", than: "0.3.0"))
        XCTAssertTrue(UpdateChecker.isNewer("0.10.0", than: "0.9.2"))
        XCTAssertTrue(UpdateChecker.isNewer("1.0", than: "0.99.99"))
        XCTAssertFalse(UpdateChecker.isNewer("0.3.0", than: "0.3.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.3", than: "0.3.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2.9", than: "0.3.0"))
    }

    func testParsesReleaseJSON() throws {
        let json = """
        {"tag_name": "v0.4.0", "html_url": "https://github.com/Donaschmi/Hoardless/releases/tag/v0.4.0",
         "body": "Notes", "draft": false, "prerelease": false}
        """
        let release = try XCTUnwrap(UpdateChecker.parse(Data(json.utf8)))
        XCTAssertEqual(release.version, "0.4.0")
        XCTAssertEqual(release.page.absoluteString, "https://github.com/Donaschmi/Hoardless/releases/tag/v0.4.0")
        XCTAssertNil(UpdateChecker.parse(Data(#"{"tag_name": "v1.0.0", "html_url": "https://x", "prerelease": true}"#.utf8)))
        XCTAssertNil(UpdateChecker.parse(Data("not json".utf8)))
    }
}

final class CleanupBasketTests: XCTestCase {
    @MainActor
    func testAddingSkipsOverlapsAndFoldersReplaceTheirContents() {
        let basket = CleanupBasket.shared
        basket.clear()
        defer { basket.clear() }

        basket.add([(URL(fileURLWithPath: "/tmp/hb/a/file1"), 10), (URL(fileURLWithPath: "/tmp/hb/b"), 5)], source: "Test")
        XCTAssertEqual(basket.items.count, 2)

        // Already in the basket, or inside something that is.
        basket.add([(URL(fileURLWithPath: "/tmp/hb/a/file1"), 10), (URL(fileURLWithPath: "/tmp/hb/b/inner"), 1)], source: "Test")
        XCTAssertEqual(basket.items.count, 2)

        // A parent folder replaces what was added from inside it.
        basket.add([(URL(fileURLWithPath: "/tmp/hb/a"), 50)], source: "Test")
        XCTAssertEqual(Set(basket.items.map(\.url.path)), ["/tmp/hb/a", "/tmp/hb/b"])
        XCTAssertEqual(basket.totalSize, 55)

        basket.remove([URL(fileURLWithPath: "/tmp/hb/b")])
        XCTAssertEqual(basket.items.map(\.url.path), ["/tmp/hb/a"])
    }

    @MainActor
    func testTrashAllMovesFilesAndEmptiesTheBasket() throws {
        let folder = try TempFolder()
        let file = try folder.file("junk.bin", bytes: 100)
        let basket = CleanupBasket.shared
        basket.clear()
        basket.add([(file, 100)], source: "Test")
        basket.trashAll()
        XCTAssertTrue(basket.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(basket.failures.isEmpty)
    }
}
