#if canImport(AVFoundation) && canImport(CoreHaptics) && canImport(Network)
import Foundation
@testable import HapticsEngine
import XCTest

final class HapticLoaderTests: XCTestCase {
    // test.mp4 has 4 s of stereo AAC, shorter than the 8192 ms of haptics the test files play
    private let hapticsDuration: TimeInterval = 8.192
    private let mediaDuration: TimeInterval = 4

    /// A loader caching into a temporary directory, which also holds the test's files.
    private struct Fixture {
        let directory: URL
        let loader: HapticLoader
        let format = TestFormat()

        init(_ test: XCTestCase) throws {
            directory = try test.makeTemporaryDirectory()
            loader = HapticLoader(
                renderCache: RenderCache(rootDirectory: directory.appendingPathComponent("cache"), version: HapticLoader.renderVersion),
                resourcesDirectory: try testResourcesDirectory()
            )
        }

        /// - Returns: The path of a new .test file of `lines`, playing 8192 ms of haptics unless
        ///   the lines say otherwise
        func hapticFile(_ lines: String..., haptics: String = "haptics 8.192") throws -> String {
            let file = directory.appendingPathComponent("\(UUID().uuidString).test")
            try Data(([haptics] + lines).joined(separator: "\n").utf8).write(to: file)
            return file.path
        }

        /// - Returns: A copy of test.mp4 in the directory
        func mediaFile() throws -> URL {
            let file = directory.appendingPathComponent("media.mp4")
            try testResource("test.mp4").write(to: file)
            return file
        }

        func load(_ path: String, playing options: HapticsOptions = .fromTheStart) async throws -> LoadedHaptics {
            try await loader.load(path, of: format, playing: options)
        }

        func metadata(of path: String) async throws -> HapticMetadata {
            try await loader.metadata(of: path, of: format)
        }

        func cachedFiles(withExtension pathExtension: String) -> [URL] {
            let cacheDirectory = directory.appendingPathComponent("cache/v\(HapticLoader.renderVersion)")
            let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == pathExtension }
        }
    }

    /// Streaming from unreachable URLs may retry for a while, which would stall loading other files.
    private func assertFailsFast<T>(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> T
    ) async rethrows -> T {
        let startDate = Date()
        let result = try await operation()
        let duration = Date().timeIntervalSince(startDate)
        XCTAssertLessThan(duration, 10, "Took \(duration) s", file: file, line: line)
        return result
    }

    private func assertLastsAsLongAsTheHaptics(_ loaded: LoadedHaptics, file: StaticString = #filePath, line: UInt = #line) {
        let duration = loaded.duration(playing: .fromTheStart)
        XCTAssertTrue((hapticsDuration...hapticsDuration + 0.1).contains(duration), "Duration \(duration)", file: file, line: line)
    }

    /// Asserts that `metadata` describes haptics shorter than their media, test.mp4
    private func assertDescribesTestMp4(_ metadata: HapticMetadata, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue((mediaDuration...mediaDuration + 0.1).contains(metadata.duration), "Duration \(metadata.duration)", file: file, line: line)
        XCTAssertTrue(metadata.referencesAudio, file: file, line: line)
        XCTAssertTrue(metadata.referencesVideo, file: file, line: line)
    }

    func testLoadsHapticsOnly() async throws {
        let fixture = try Fixture(self)

        let loaded = try await fixture.load(try fixture.hapticFile())

        XCTAssertEqual(loaded.patterns.flatMap(\.events).count, 1)
        XCTAssertEqual(loaded.audio, [])
        assertLastsAsLongAsTheHaptics(loaded)
    }

    func testTurnsPatternsIntoThoseTheOptionsPlay() async throws {
        let fixture = try Fixture(self)
        let options = HapticsOptions(seek: 1, amplitudeScale: 0.5, frequencyOffset: 0, durationScale: 2)

        let loaded = try await fixture.load(try fixture.hapticFile(), playing: options)

        XCTAssertEqual(loaded.hapticsOptions, options)
        XCTAssertEqual(loaded.patterns, loaded.content.patterns.map { $0.playing(options) })
        XCTAssertEqual(loaded.patterns.flatMap(\.events).map(\.intensity), [0.5])
    }

    func testExtractsStreamedMediaAudioOnce() async throws {
        let fixture = try Fixture(self)
        let server = try await TestHttpServer(content: try testResource("test.mp4"))
        defer { server.close() }
        let path = try fixture.hapticFile("media \(server.url)")

        let loaded = try await fixture.load(path)
        let requestCountAfterExtracting = server.requestCount
        let reloaded = try await fixture.load(path)

        XCTAssertGreaterThan(requestCountAfterExtracting, 0)
        XCTAssertEqual(loaded.audio.count, 1)
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav").count, 1)
        assertLastsAsLongAsTheHaptics(loaded)
        XCTAssertEqual(reloaded.audio.map(\.file), loaded.audio.map(\.file))
        XCTAssertEqual(server.requestCount, requestCountAfterExtracting)
    }

    func testExtractsAudioOnceForMediaAtDifferentVolumes() async throws {
        let fixture = try Fixture(self)
        let mediaUrl = try fixture.mediaFile().absoluteString

        let fullVolumeLoaded = try await fixture.load(try fixture.hapticFile("media \(mediaUrl)"))
        let halfVolumeLoaded = try await fixture.load(try fixture.hapticFile("media \(mediaUrl)?hl_volume=0.5"))

        XCTAssertEqual(fullVolumeLoaded.audio.map(\.linkVolume), [fullVolume])
        XCTAssertEqual(halfVolumeLoaded.audio.map(\.linkVolume), [0.5])
        XCTAssertEqual(halfVolumeLoaded.audio.map(\.file), fullVolumeLoaded.audio.map(\.file))
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav").count, 1)
    }

    func testStreamsMediaWithoutTheVolumeOfItsUrl() async throws {
        let fixture = try Fixture(self)
        let server = try await TestHttpServer(content: try testResource("test.mp4"))
        defer { server.close() }

        let loaded = try await fixture.load(try fixture.hapticFile("media \(server.url)?token=abc&hl_volume=0.5"))

        XCTAssertEqual(loaded.audio.map(\.linkVolume), [0.5])
        XCTAssertFalse(server.requestLines.isEmpty)
        for requestLine in server.requestLines {
            XCTAssertTrue(requestLine.contains("?token=abc "), requestLine)
            XCTAssertFalse(requestLine.contains("hl_volume"), requestLine)
        }
    }

    func testPlaysHapticsWithoutMediaThatIsUnreachable() async throws {
        let fixture = try Fixture(self)
        let path = try fixture.hapticFile("media \(try await TestHttpServer.unreachableURL())")

        let loaded = try await assertFailsFast { try await fixture.load(path) }

        XCTAssertEqual(loaded.patterns.flatMap(\.events).count, 1)
        XCTAssertEqual(loaded.audio, [])
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav"), [])
    }

    func testPlaysHapticsWithoutMediaFilesThatAreMissing() async throws {
        let fixture = try Fixture(self)
        let missingPath = fixture.directory.appendingPathComponent("missing.mp4").path

        let loaded = try await fixture.load(try fixture.hapticFile("media \(missingPath)"))

        XCTAssertEqual(loaded.audio, [])
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav"), [])
    }

    func testExtractsAudioOfMediaInTheFilesystem() async throws {
        let fixture = try Fixture(self)

        let loaded = try await fixture.load(try fixture.hapticFile("media \(try fixture.mediaFile().path)"))

        XCTAssertEqual(loaded.audio.count, 1)
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav").count, 1)
        assertLastsAsLongAsTheHaptics(loaded)
    }

    func testExtractsAudioOfMediaAtFileUrls() async throws {
        let fixture = try Fixture(self)

        let loaded = try await fixture.load(try fixture.hapticFile("media \(try fixture.mediaFile().absoluteString)"))

        XCTAssertEqual(loaded.audio.count, 1)
    }

    func testExtractsAudioOfMediaNextToFilesInTheFilesystem() async throws {
        let fixture = try Fixture(self)
        _ = try fixture.mediaFile()

        let loaded = try await fixture.load(try fixture.hapticFile("media media.mp4"))

        XCTAssertEqual(loaded.audio.count, 1)
    }

    func testExtractsAudioOfMediaNextToFilesInTheResources() async throws {
        let fixture = try Fixture(self)

        let loaded = try await fixture.load("linking-test-mp4.test")

        XCTAssertEqual(loaded.audio.count, 1)
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav").count, 1)
        assertLastsAsLongAsTheHaptics(loaded)
    }

    func testIgnoresLinksThatAreNeitherHttpUrlsNorPaths() async throws {
        let fixture = try Fixture(self)

        let loaded = try await fixture.load(try fixture.hapticFile("media ipod-library://item/item.mp3?id=1"))

        XCTAssertEqual(loaded.audio, [])
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav"), [])
    }

    func testPlaysEachClipFromItsStartInTheOrderTheyStart() async throws {
        let fixture = try Fixture(self)
        let mediaPath = try fixture.mediaFile().path

        let loaded = try await fixture.load(try fixture.hapticFile("media \(mediaPath) 2", "media \(mediaPath) 1 0.5", haptics: "haptics 1"))

        XCTAssertEqual(loaded.audio.map(\.clip.start), [1, 2])
        XCTAssertEqual(loaded.audio.map(\.clip.duration), [0.5, nil])
        XCTAssertEqual(loaded.audio.map(\.fileDuration), [mediaDuration, mediaDuration])
        XCTAssertEqual(loaded.duration(playing: .fromTheStart), 2 + mediaDuration)
    }

    func testCutsClipsOffAtTheirDuration() async throws {
        let fixture = try Fixture(self)

        let loaded = try await fixture.load(try fixture.hapticFile("media \(try fixture.mediaFile().path) 0 1", haptics: "haptics 0.5"))

        XCTAssertEqual(loaded.duration(playing: .fromTheStart), 1)
    }

    func testReadsTheFilesNextToTheHapticFile() async throws {
        let fixture = try Fixture(self)
        try Data("extra".utf8).write(to: fixture.directory.appendingPathComponent("extra.txt"))

        let loaded = try await fixture.load(try fixture.hapticFile("sibling extra.txt"))

        XCTAssertEqual(loaded.patterns.count, 1)
    }

    func testFailsToLoadFilesWhoseSiblingsAreMissing() async throws {
        let fixture = try Fixture(self)
        let path = try fixture.hapticFile("sibling missing.txt")

        do {
            _ = try await fixture.load(path)
            XCTFail("Loaded a file whose sibling is missing")
        } catch {}
    }

    func testFailsToLoadMissingFiles() async throws {
        let fixture = try Fixture(self)
        let missingPath = fixture.directory.appendingPathComponent("missing.test").path

        do {
            _ = try await fixture.load(missingPath)
            XCTFail("Loaded a missing file")
        } catch {}
    }

    func testFailsToLoadFilesTheFormatRejects() async throws {
        let fixture = try Fixture(self)
        let path = try fixture.hapticFile("invalid")

        do {
            _ = try await fixture.load(path)
            XCTFail("Loaded a file the format rejects")
        } catch is InvalidTestFile {}
    }

    func testReadsMetadataOfHapticsOnly() async throws {
        let fixture = try Fixture(self)

        let metadata = try await fixture.metadata(of: try fixture.hapticFile())

        XCTAssertEqual(metadata.mediaPaths, [])
        XCTAssertNil(metadata.mediaPath)
        XCTAssertTrue((hapticsDuration...hapticsDuration + 0.1).contains(metadata.duration), "Duration \(metadata.duration)")
        XCTAssertFalse(metadata.referencesAudio)
        XCTAssertFalse(metadata.referencesVideo)
    }

    func testReadsMetadataOfMediaInTheFilesystem() async throws {
        let fixture = try Fixture(self)
        let mediaPath = try fixture.mediaFile().path

        let metadata = try await fixture.metadata(of: try fixture.hapticFile("media \(mediaPath)", haptics: "haptics 1"))

        XCTAssertEqual(metadata.mediaPaths, [mediaPath])
        XCTAssertEqual(metadata.mediaPath, mediaPath)
        assertDescribesTestMp4(metadata)
    }

    func testReadsMetadataOfMediaNextToFilesInTheFilesystem() async throws {
        let fixture = try Fixture(self)
        let mediaPath = try fixture.mediaFile().path

        let metadata = try await fixture.metadata(of: try fixture.hapticFile("media media.mp4", haptics: "haptics 1"))

        XCTAssertEqual(metadata.mediaPaths, [mediaPath])
        assertDescribesTestMp4(metadata)
    }

    func testReadsMetadataOfMediaAtFileUrls() async throws {
        let fixture = try Fixture(self)
        let mediaFile = try fixture.mediaFile()

        let metadata = try await fixture.metadata(of: try fixture.hapticFile("media \(mediaFile.absoluteString)", haptics: "haptics 1"))

        XCTAssertEqual(metadata.mediaPaths, [mediaFile.path])
        assertDescribesTestMp4(metadata)
    }

    func testReadsMetadataOfStreamedMedia() async throws {
        let fixture = try Fixture(self)
        let server = try await TestHttpServer(content: try testResource("test.mp4"))
        defer { server.close() }

        let metadata = try await fixture.metadata(of: try fixture.hapticFile("media \(server.url)", haptics: "haptics 1"))

        XCTAssertEqual(metadata.mediaPaths, [server.url])
        assertDescribesTestMp4(metadata)
        XCTAssertEqual(fixture.cachedFiles(withExtension: "wav"), [])
    }

    func testReadsMetadataOfMediaNextToFilesInTheResources() async throws {
        let fixture = try Fixture(self)

        let metadata = try await fixture.metadata(of: "linking-test-mp4.test")

        XCTAssertEqual(metadata.mediaPaths, ["test.mp4"])
        XCTAssertTrue((hapticsDuration...hapticsDuration + 0.1).contains(metadata.duration), "Duration \(metadata.duration)")
        XCTAssertTrue(metadata.referencesAudio)
        XCTAssertTrue(metadata.referencesVideo)
    }

    func testReadsMetadataOfSeveralClipsInTheOrderTheyStart() async throws {
        let fixture = try Fixture(self)
        let mediaPath = try fixture.mediaFile().path
        let server = try await TestHttpServer(content: try testResource("test.mp4"))
        defer { server.close() }

        let metadata = try await fixture.metadata(of: try fixture.hapticFile("media \(server.url) 1 2", "media \(mediaPath) 0.5", haptics: "haptics 1"))

        XCTAssertEqual(metadata.mediaPaths, [mediaPath, server.url])
        XCTAssertTrue((4.5...4.6).contains(metadata.duration), "Duration \(metadata.duration)")
    }

    func testReadsMetadataOfStreamedMediaWithoutTheVolumeOfItsUrl() async throws {
        let fixture = try Fixture(self)
        let server = try await TestHttpServer(content: try testResource("test.mp4"))
        defer { server.close() }

        let metadata = try await fixture.metadata(of: try fixture.hapticFile("media \(server.url)?token=abc&hl_volume=0.5", haptics: "haptics 1"))

        XCTAssertEqual(metadata.mediaPaths, ["\(server.url)?token=abc"])
        assertDescribesTestMp4(metadata)
        for requestLine in server.requestLines {
            XCTAssertFalse(requestLine.contains("hl_volume"), requestLine)
        }
    }

    func testReadsMetadataOfUnreachableMediaFromTheHaptics() async throws {
        let fixture = try Fixture(self)
        let url = try await TestHttpServer.unreachableURL()

        let metadata = try await assertFailsFast { try await fixture.metadata(of: try fixture.hapticFile("media \(url)")) }

        XCTAssertEqual(metadata.mediaPaths, [url])
        XCTAssertTrue((hapticsDuration...hapticsDuration + 0.1).contains(metadata.duration), "Duration \(metadata.duration)")
        XCTAssertFalse(metadata.referencesAudio)
        XCTAssertFalse(metadata.referencesVideo)
    }

    func testLastsAsLongAsTheStretchedAudio() {
        let audio = LoadedAudio(clip: MediaClip(link: "a.mp4", start: 1), file: URL(fileURLWithPath: "/a.wav"), linkVolume: 1, fileDuration: 4)
        let loaded = LoadedHaptics(content: HapticContent(), hapticsOptions: .fromTheStart, patterns: [], hapticsDuration: 1, audio: [audio])

        XCTAssertEqual(loaded.duration(playing: HapticsOptions(seek: 0, amplitudeScale: 1, frequencyOffset: 0, durationScale: 2)), 2 + 8)
        XCTAssertEqual(loaded.duration(playing: HapticsOptions(seek: 1, amplitudeScale: 1, frequencyOffset: 0, durationScale: 1)), 1 + 4 - 1)
    }

    func testStretchesTheAudioAtMostTwofold() {
        let audio = LoadedAudio(clip: MediaClip(link: "a.mp4"), file: URL(fileURLWithPath: "/a.wav"), linkVolume: 1, fileDuration: 4)
        let loaded = LoadedHaptics(content: HapticContent(), hapticsOptions: .fromTheStart, patterns: [], hapticsDuration: 1, audio: [audio])

        XCTAssertEqual(loaded.duration(playing: HapticsOptions(seek: 0, amplitudeScale: 1, frequencyOffset: 0, durationScale: 4)), 8)
        XCTAssertEqual(loaded.duration(playing: HapticsOptions(seek: 0, amplitudeScale: 1, frequencyOffset: 0, durationScale: 0.1)), 2)
    }

    func testCutsStretchedClipsOffInTheStretchedTime() {
        let audio = LoadedAudio(clip: MediaClip(link: "a.mp4", start: 1, duration: 1), file: URL(fileURLWithPath: "/a.wav"), linkVolume: 1, fileDuration: 4)
        let loaded = LoadedHaptics(content: HapticContent(), hapticsOptions: .fromTheStart, patterns: [], hapticsDuration: 0, audio: [audio])

        XCTAssertEqual(loaded.duration(playing: HapticsOptions(seek: 0, amplitudeScale: 1, frequencyOffset: 0, durationScale: 3)), 3 + 3)
    }
}
#endif
