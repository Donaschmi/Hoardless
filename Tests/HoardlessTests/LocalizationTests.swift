import XCTest

final class LocalizationTests: XCTestCase {
    private var resources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
    }

    private func placeholders(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%(lld|@|%)")
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { (text as NSString).substring(with: $0.range) }.sorted()
    }

    func testFrenchStringsParseAndKeepTheirPlaceholders() throws {
        let url = resources.appendingPathComponent("fr.lproj/Localizable.strings")
        let table = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "fr strings don't parse")
        XCTAssertGreaterThan(table.count, 250)
        for (key, value) in table {
            XCTAssertEqual(placeholders(key), placeholders(value), "placeholders differ for \"\(key)\"")
            XCTAssertFalse(value.isEmpty, "empty translation for \"\(key)\"")
        }
    }
}
