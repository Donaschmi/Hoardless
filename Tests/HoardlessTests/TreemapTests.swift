import XCTest
@testable import Hoardless

final class TreemapTests: XCTestCase {
    private func nodes(_ sizes: [Int64]) -> [FileNode] {
        sizes.enumerated().map { index, size in
            FileNode(url: URL(fileURLWithPath: "/tmp/item\(index)"), isDirectory: false, size: size)
        }
    }

    func testTilesFillTheBoundsWithoutOverlapping() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 500)
        let tiles = TreemapLayout.layout(nodes([500, 300, 120, 50, 20, 7, 3]), in: bounds)
        XCTAssertEqual(tiles.count, 7)

        let area = tiles.reduce(0.0) { $0 + Double($1.1.width * $1.1.height) }
        XCTAssertEqual(area, Double(bounds.width * bounds.height), accuracy: 1)

        for (_, rect) in tiles {
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect), "\(rect) is outside")
        }
        for i in tiles.indices {
            for j in tiles.indices where j > i {
                let overlap = tiles[i].1.intersection(tiles[j].1)
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.5, "tiles \(i) and \(j) overlap")
            }
        }
    }

    func testTileAreaFollowsSize() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
        let tiles = TreemapLayout.layout(nodes([300, 100]), in: bounds)
        let areas = tiles.map { Double($0.1.width * $0.1.height) }
        XCTAssertEqual(areas[0] / areas[1], 3, accuracy: 0.01)
    }

    func testEmptyInputsGiveNoTiles() {
        XCTAssertTrue(TreemapLayout.layout(nodes([0, 0]), in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
        XCTAssertTrue(TreemapLayout.layout(nodes([10]), in: .zero).isEmpty)
        XCTAssertTrue(TreemapLayout.layout([], in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
    }
}
