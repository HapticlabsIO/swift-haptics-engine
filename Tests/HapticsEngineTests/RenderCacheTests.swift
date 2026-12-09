import Foundation
@testable import HapticsEngine
import XCTest

final class RenderCacheTests: XCTestCase {
    private struct StreamBrokeOff: Error {}

    private func write(_ text: String, to file: URL) throws {
        try Data(text.utf8).write(to: file)
    }

    private func text(of file: URL) throws -> String {
        String(decoding: try Data(contentsOf: file), as: UTF8.self)
    }

    func testRendersOnceThenReusesTheFile() async throws {
        let root = try makeTemporaryDirectory()
        var renderCount = 0
        let render = { (file: URL) in
            renderCount += 1
            try self.write("rendered", to: file)
        }

        let first = try await RenderCache(rootDirectory: root, version: 1).file(named: "a.wav", renderingWith: render)
        let second = try await RenderCache(rootDirectory: root, version: 1).file(named: "a.wav", renderingWith: render)

        XCTAssertEqual(renderCount, 1)
        XCTAssertEqual(first, second)
        XCTAssertEqual(try text(of: second), "rendered")
    }

    func testKeepsNothingOfFailedRenders() async throws {
        let root = try makeTemporaryDirectory()
        let cache = RenderCache(rootDirectory: root, version: 1)

        do {
            _ = try await cache.file(named: "a.wav") { file in
                try self.write("partial", to: file)
                throw StreamBrokeOff()
            }
            XCTFail("Rendering didn't fail")
        } catch is StreamBrokeOff {}

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("v1").path), [])
        let retried = try await cache.file(named: "a.wav") { try self.write("retried", to: $0) }
        XCTAssertEqual(try text(of: retried), "retried")
    }

    func testDropsOtherVersionsAndPartialFilesOfKilledRenderers() throws {
        let root = try makeTemporaryDirectory()
        let fileManager = FileManager.default
        let oldVersionDirectory = root.appendingPathComponent("v0")
        let currentDirectory = root.appendingPathComponent("v1")
        try fileManager.createDirectory(at: oldVersionDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: currentDirectory, withIntermediateDirectories: true)
        let oldVersionFile = oldVersionDirectory.appendingPathComponent("a.wav")
        try write("old", to: oldVersionFile)
        let cachedFile = currentDirectory.appendingPathComponent("a.wav")
        try write("cached", to: cachedFile)
        let abandonedPartialFile = currentDirectory.appendingPathComponent("b.wav.123.partial")
        try write("abandoned", to: abandonedPartialFile)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * 60 * 60)], ofItemAtPath: abandonedPartialFile.path)
        let renderingPartialFile = currentDirectory.appendingPathComponent("c.wav.456.partial")
        try write("rendering", to: renderingPartialFile)

        RenderCache(rootDirectory: root, version: 1).dropStaleFiles()

        XCTAssertFalse(fileManager.fileExists(atPath: oldVersionFile.path))
        XCTAssertTrue(fileManager.fileExists(atPath: cachedFile.path))
        XCTAssertFalse(fileManager.fileExists(atPath: abandonedPartialFile.path))
        XCTAssertTrue(fileManager.fileExists(atPath: renderingPartialFile.path))
    }

    func testClearDeletesAllFiles() async throws {
        let cache = RenderCache(rootDirectory: try makeTemporaryDirectory(), version: 1)
        let file = try await cache.file(named: "a.wav") { try self.write("rendered", to: $0) }

        cache.clear()

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
