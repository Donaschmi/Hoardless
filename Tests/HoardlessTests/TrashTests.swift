import XCTest
@testable import Hoardless

final class TrashTests: XCTestCase {
    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    private func isProtected(_ path: String) -> Bool {
        Trash.isProtected(URL(fileURLWithPath: path))
    }

    func testSystemFoldersAreProtected() {
        for path in ["/", "/Applications", "/Library", "/System", "/Users", "/usr", "/private", "/Volumes"] {
            XCTAssertTrue(isProtected(path), path)
        }
        XCTAssertTrue(isProtected("/System/Library/CoreServices"))
        XCTAssertTrue(isProtected("/usr/local/bin/tool"))
    }

    func testHomeAndItsMainFoldersAreProtected() {
        XCTAssertTrue(isProtected(home))
        for folder in ["Library", "Library/Caches", "Documents", "Desktop", "Downloads", "Pictures", ".Trash"] {
            XCTAssertTrue(isProtected(home + "/" + folder), folder)
        }
    }

    func testTrailingSlashAndDotsDoNotBypassProtection() {
        XCTAssertTrue(isProtected(home + "/Documents/"))
        XCTAssertTrue(isProtected(home + "/Documents/../Desktop"))
        XCTAssertTrue(isProtected(home + "/./Library"))
    }

    func testOrdinaryItemsAreNotProtected() {
        XCTAssertFalse(isProtected(home + "/Documents/report.pdf"))
        XCTAssertFalse(isProtected(home + "/Library/Caches/com.example.app"))
        XCTAssertFalse(isProtected(home + "/Downloads/installer.dmg"))
        XCTAssertFalse(isProtected("/Applications/Example.app"))
    }

    func testProtectedItemsAreNeverMoved() {
        let result = Trash.move([URL(fileURLWithPath: home + "/Documents")])
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(result.failed.count, 1)
    }
}
