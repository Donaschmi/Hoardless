import Foundation
import XCTest

/// A temporary folder that is removed when the test ends.
final class TempFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("HoardlessTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// Writes `count` bytes made from `seed` at `path` (folders are created as needed).
    @discardableResult
    func file(_ path: String, bytes count: Int, seed: UInt8 = 1) throws -> URL {
        let target = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var data = Data(count: count)
        for i in 0..<count { data[i] = UInt8(truncatingIfNeeded: i &* 31 &+ Int(seed)) }
        try data.write(to: target)
        return target
    }

    @discardableResult
    func hardLink(_ path: String, to original: URL) throws -> URL {
        let target = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: original, to: target)
        return target
    }

    /// Makes an APFS clone, or skips the test on file systems without clones.
    @discardableResult
    func clone(_ path: String, of original: URL) throws -> URL {
        let target = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        guard clonefile(original.path, target.path, 0) == 0 else {
            throw XCTSkip("This file system can't make clones")
        }
        return target
    }
}
