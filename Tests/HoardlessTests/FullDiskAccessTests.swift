import XCTest
@testable import Hoardless

final class FullDiskAccessTests: XCTestCase {
    func testReadableFoldersMeanAccess() throws {
        let home = try TempFolder()
        try home.file("Library/Mail/inbox", bytes: 10)
        XCTAssertTrue(FullDiskAccess.check(home: home.url))
    }

    func testNothingToTestMeansNothingHidden() throws {
        let home = try TempFolder()
        XCTAssertTrue(FullDiskAccess.check(home: home.url))
    }

    func testUnreadableFoldersMeanNoAccess() throws {
        let home = try TempFolder()
        let mail = home.url.appendingPathComponent("Library/Mail")
        try FileManager.default.createDirectory(at: mail, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: mail.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mail.path) }
        XCTAssertFalse(FullDiskAccess.check(home: home.url))
    }
}
