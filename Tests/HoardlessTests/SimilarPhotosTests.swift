import XCTest
import AppKit
@testable import Hoardless

final class SimilarPhotosTests: XCTestCase {
    func testTreeFindsExactlyTheHashesInRange() {
        var generator = SystemRandomNumberGenerator()
        let hashes = (0..<3000).map { _ in UInt64.random(in: .min ... .max, using: &generator) }
        var tree = HammingTree()
        for (i, hash) in hashes.enumerated() { tree.insert(hash, id: i) }

        for probe in hashes.prefix(50) {
            for distance in [0, 3, 6, 10] {
                let expected = Set(hashes.indices.filter { (hashes[$0] ^ probe).nonzeroBitCount <= distance })
                XCTAssertEqual(Set(tree.query(probe, within: distance)), expected)
            }
        }
    }

    func testTreeKeepsEqualHashes() {
        var tree = HammingTree()
        tree.insert(42, id: 0)
        tree.insert(42, id: 1)
        tree.insert(43, id: 2)
        XCTAssertEqual(Set(tree.query(42, within: 0)), [0, 1])
        XCTAssertEqual(Set(tree.query(42, within: 1)), [0, 1, 2])
        XCTAssertTrue(HammingTree().query(1, within: 64).isEmpty)
    }

    private func photo(_ name: String, hash: UInt64, pixels: Int = 100) -> PhotoInfo {
        PhotoInfo(url: URL(fileURLWithPath: "/tmp/\(name).jpg"), size: Int64(pixels), modified: Date(),
                  pixels: pixels, hash: hash)
    }

    func testGroupingIsTransitiveAndPutsTheBestFirst() {
        let base: UInt64 = 0xF0F0_F0F0_F0F0_F0F0
        let list = [
            photo("a", hash: base, pixels: 100),
            photo("b", hash: base ^ 0b111, pixels: 400),       // 3 bits from a
            photo("c", hash: base ^ 0b111_111, pixels: 50),    // 3 bits from b, 6 from a
            photo("far", hash: ~base),
        ]
        let groups = SimilarPhotoFinder.group(list, maxDistance: 3, cancel: CancelFlag())
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].photos.map(\.name), ["b.jpg", "a.jpg", "c.jpg"])
    }

    func testHashCacheChecksSizeAndDate() throws {
        let folder = try TempFolder()
        let cacheURL = folder.url.appendingPathComponent("cache/hashes.json")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let file = FoundFile(url: folder.url.appendingPathComponent("p.jpg"), size: 1000, modified: date, opened: date)
        try folder.file("p.jpg", bytes: 1000)

        let cache = PhotoHashCache(fileURL: cacheURL)
        XCTAssertNil(cache.lookup(file))
        cache.store(file, hash: 99, pixels: 12)
        cache.save(seen: [file.url.path])

        let reloaded = PhotoHashCache(fileURL: cacheURL)
        XCTAssertEqual(reloaded.lookup(file)?.hash, 99)
        let edited = FoundFile(url: file.url, size: 1000, modified: date.addingTimeInterval(5), opened: date)
        XCTAssertNil(reloaded.lookup(edited), "a changed file must be hashed again")
        let resized = FoundFile(url: file.url, size: 2000, modified: date, opened: date)
        XCTAssertNil(reloaded.lookup(resized))

        // Entries for deleted files are dropped on save.
        try FileManager.default.removeItem(at: file.url)
        reloaded.save(seen: [])
        XCTAssertEqual(PhotoHashCache(fileURL: cacheURL).count, 0)
    }

    func testFindsLookAlikePhotosAndUsesTheCache() throws {
        let folder = try TempFolder()
        try writeGradientPNG(folder.url.appendingPathComponent("big.png"), width: 400, height: 300)
        try writeGradientPNG(folder.url.appendingPathComponent("small.png"), width: 200, height: 150)
        let cache = PhotoHashCache(fileURL: nil)

        let groups = SimilarPhotoFinder.find(in: folder.url, maxDistance: 6, cancel: CancelFlag(), cache: cache) { _ in }
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.photos.first?.name, "big.png", "the photo with the most pixels comes first")
        XCTAssertEqual(cache.count, 2)
    }

    /// A gradient with a dark disc and light per-pixel noise. The big shapes survive resizing, so both sizes
    /// get nearly the same hash; the noise keeps the file over the 20 KB minimum for photos.
    private func writeGradientPNG(_ url: URL, width: Int, height: Int) throws {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 12345
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_103_515_245 &+ 12345
                let noise = Int((seed >> 16) % 40) - 20
                let dx = Double(x - width / 2) / Double(width / 4)
                let dy = Double(y - height / 2) / Double(height / 4)
                let inDisc = dx * dx + dy * dy < 1
                let shade = 255 * x / width
                let i = (y * width + x) * 4
                pixels[i] = UInt8(clamping: (inDisc ? 20 : shade) + noise)
                pixels[i + 1] = UInt8(clamping: (inDisc ? 20 : 255 - shade) + noise)
                pixels[i + 2] = UInt8(clamping: 128 + noise)
            }
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32))
        let target = try XCTUnwrap(rep.bitmapData)
        pixels.withUnsafeBytes { source in
            target.update(from: source.bindMemory(to: UInt8.self).baseAddress!, count: pixels.count)
        }
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(data.count, 20_000)
        try data.write(to: url)
    }
}
