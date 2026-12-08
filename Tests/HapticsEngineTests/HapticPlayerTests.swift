#if canImport(AVFoundation) && canImport(CoreHaptics)
import AVFoundation
import CoreHaptics
import Foundation
@testable import HapticsEngine
import XCTest

@MainActor
final class HapticPlayerTests: XCTestCase {
    private let player = HapticPlayer(format: TestFormat())

    /// - Returns: The path of a new .test file of `lines`, lasting 100 ms by default
    private func hapticFile(_ lines: String...) throws -> String {
        let file = try makeTemporaryDirectory().appendingPathComponent("effect.test")
        try Data((lines.isEmpty ? ["haptics 0.1"] : lines).joined(separator: "\n").utf8).write(to: file)
        // The engine outlives each test
        addTeardownBlock { @MainActor in HapticEngine.shared.unloadAll(of: TestFormat()) }
        return file.path
    }

    /// - Returns: The expectation that the playback completes, and what aborts it
    private func play(_ path: String) -> (completion: XCTestExpectation, abort: @MainActor () -> Void) {
        let completion = expectation(description: "Playback of \(path) completes")
        let abort = player.play(path: path) { completion.fulfill() }
        return (completion, abort)
    }

    private func getMetadata(of path: String) async -> HapticMetadata? {
        await withCheckedContinuation { continuation in
            player.getMetadata(path: path) { continuation.resume(returning: $0) }
        }
    }

    private func renderedFiles(withExtension pathExtension: String) throws -> [URL] {
        let cachesDirectory = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let cacheDirectory = cachesDirectory.appendingPathComponent("hapticlabsHapticsEngineCache/v\(HapticLoader.renderVersion)")
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == pathExtension }
    }

    func testCompletesAfterPlaying() async throws {
        let playback = play(try hapticFile())

        await fulfillment(of: [playback.completion], timeout: 5)
    }

    func testCompletesOnceWhenAbortedAfterCompleting() async throws {
        let playback = play(try hapticFile())
        await fulfillment(of: [playback.completion], timeout: 5)

        // Fulfilling the expectation again fails the test
        playback.abort()
    }

    func testCompletesWhenAbortedWhileLoading() async throws {
        let playback = play(try hapticFile("haptics 8"))

        playback.abort()

        await fulfillment(of: [playback.completion], timeout: 1)
    }

    func testCompletesWhenAbortedWhilePlaying() async throws {
        let path = try hapticFile("haptics 8")
        player.preload(path: path)
        // Waits for the preload, as loads run one after another
        await fulfillment(of: [play(try hapticFile()).completion], timeout: 5)
        let playback = play(path)

        playback.abort()

        await fulfillment(of: [playback.completion], timeout: 1)
    }

    func testReportsWhenTheSoughtPlaybackStarted() async throws {
        let path = try hapticFile("haptics 8")
        let started = expectation(description: "Playback starts")
        var start: PlaybackStart?
        let beforePlaying = CMClockGetTime(CMClockGetHostTimeClock()).seconds

        _ = player.play(path: path, seek: 1, durationScale: 4, onStart: {
            start = $0
            started.fulfill()
        }, completion: {})

        await fulfillment(of: [started], timeout: 5)
        let reported = try XCTUnwrap(start)
        XCTAssert((beforePlaying - 1...CMClockGetTime(CMClockGetHostTimeClock()).seconds - 1).contains(reported.hostTime))
        // Stretched at most twofold
        XCTAssertEqual(reported.mediaRate, 0.5)
    }

    func testDoesNotReportTheStartOfPlaybacksAbortedWhileLoading() async throws {
        let completion = expectation(description: "Playback completes")
        let notStarted = expectation(description: "Playback starts")
        notStarted.isInverted = true
        let abort = player.play(path: try hapticFile(), onStart: { _ in notStarted.fulfill() }) { completion.fulfill() }

        abort()

        await fulfillment(of: [completion], timeout: 1)
        // Waits for the load, as loads run one after another
        await fulfillment(of: [play(try hapticFile()).completion], timeout: 5)
        await fulfillment(of: [notStarted], timeout: 0)
    }

    func testCompletesPlayingFilesThatCantBeRead() async throws {
        let missingPath = try makeTemporaryDirectory().appendingPathComponent("missing.test").path

        await fulfillment(of: [play(missingPath).completion], timeout: 5)
        await fulfillment(of: [play(try hapticFile("invalid")).completion], timeout: 5)
    }

    func testPlaysPreloadedFiles() async throws {
        let path = try hapticFile()
        player.preload(path: path)

        await fulfillment(of: [play(path).completion], timeout: 5)
    }

    func testPlaysFilesUnloadedWhilePreloading() async throws {
        let path = try hapticFile()
        player.preload(path: path)
        player.unload(path: path)

        await fulfillment(of: [play(path).completion], timeout: 5)
    }

    func testCompletesPreloadsOnceLoaded() async throws {
        let loaded = expectation(description: "Preload completes")

        player.preload(path: try hapticFile()) { loaded.fulfill() }

        await fulfillment(of: [loaded], timeout: 5)
    }

    func testCompletesPreloadsOfPreloadedFilesRightAway() async throws {
        let path = try hapticFile()
        let firstLoaded = expectation(description: "First preload completes")
        player.preload(path: path) { firstLoaded.fulfill() }
        await fulfillment(of: [firstLoaded], timeout: 5)

        var isLoaded = false
        player.preload(path: path) { isLoaded = true }

        XCTAssertTrue(isLoaded)
    }

    func testCompletesEveryPreloadOfAFileStillPreloading() async throws {
        let path = try hapticFile()
        let loaded = expectation(description: "Both preloads complete")
        loaded.expectedFulfillmentCount = 2

        player.preload(path: path) { loaded.fulfill() }
        player.preload(path: path) { loaded.fulfill() }

        await fulfillment(of: [loaded], timeout: 5)
    }

    func testCompletesPreloadsOfFilesUnloadedWhilePreloading() async throws {
        let path = try hapticFile()
        let loaded = expectation(description: "Preload completes")

        player.preload(path: path) { loaded.fulfill() }
        player.unload(path: path)

        await fulfillment(of: [loaded], timeout: 5)
    }

    func testKeepsTheLatestPreloadOfAFileUnloadedWhilePreloading() async throws {
        let path = try hapticFile()
        let loaded = expectation(description: "Both preloads complete")
        loaded.expectedFulfillmentCount = 2
        player.preload(path: path) { loaded.fulfill() }
        player.unload(path: path)
        player.preload(path: path) { loaded.fulfill() }
        await fulfillment(of: [loaded], timeout: 5)

        var isLoaded = false
        player.preload(path: path) { isLoaded = true }

        XCTAssertTrue(isLoaded)
    }

    func testPreloadsFilesByTheirFormat() async throws {
        let path = try hapticFile()
        let otherPlayer = HapticPlayer(format: TestFormat(name: ".other"))
        let loaded = expectation(description: "Both preloads complete")
        loaded.expectedFulfillmentCount = 2
        player.preload(path: path) { loaded.fulfill() }
        otherPlayer.preload(path: path) { loaded.fulfill() }
        await fulfillment(of: [loaded], timeout: 5)
        addTeardownBlock { @MainActor in HapticEngine.shared.unloadAll(of: TestFormat(name: ".other")) }

        otherPlayer.unloadAll()

        var isLoaded = false
        player.preload(path: path) { isLoaded = true }
        XCTAssertTrue(isLoaded)
        var isOtherLoaded = false
        otherPlayer.preload(path: path) { isOtherLoaded = true }
        XCTAssertFalse(isOtherLoaded)
    }

    func testExtractsAudioAgainAfterClearingTheCache() async throws {
        let mediaFile = try makeTemporaryDirectory().appendingPathComponent("media.mp4")
        try testResource("test.mp4").write(to: mediaFile)
        let path = try hapticFile("haptics 0.1", "media \(mediaFile.path)")
        player.preload(path: path)
        player.clearCache()

        // Loads after clearing, as loads and cache changes run one after another
        await fulfillment(of: [play(path).completion], timeout: 10)

        XCTAssertEqual(try renderedFiles(withExtension: "wav").count, 1)
    }

    func testPreparesTheAudioOfEachClipToBeStretched() throws {
        // 1 s of mono silence at 48 kHz
        let audioFile = try makeTemporaryDirectory().appendingPathComponent("audio.wav")
        let wavWriter = try WavWriter(file: audioFile, sampleRate: 48000, pcmChannelCount: 1)
        try wavWriter.write(Data(count: 96000))
        try wavWriter.close()
        let audio = LoadedAudio(clip: MediaClip(link: "audio.wav"), file: audioFile, linkVolume: 0.25, fileDuration: 1)
        let loaded = LoadedHaptics(content: HapticContent(), hapticsOptions: .fromTheStart, patterns: [], hapticsDuration: 0, audio: [audio, audio])

        let playable = PlayableHaptics(loaded)

        let first = try XCTUnwrap(playable.takeAudioPlayer(for: 0))
        XCTAssertTrue(first.enableRate)
        // Another playback of the same clip gets a player of its own
        let second = try XCTUnwrap(playable.takeAudioPlayer(for: 0))
        XCTAssertFalse(first === second)
        playable.giveBack(first, for: 0)
        XCTAssertTrue(try XCTUnwrap(playable.takeAudioPlayer(for: 0)) === first)
    }

    func testMutesTheAudioOfPlaybacks() async throws {
        let mediaFile = try makeTemporaryDirectory().appendingPathComponent("media.mp4")
        try testResource("test.mp4").write(to: mediaFile)
        let path = try hapticFile("haptics 0.1", "media \(mediaFile.path)")
        addTeardownBlock { @MainActor in self.player.isAudioMuted = false }

        player.isAudioMuted = true
        let playback = play(path)

        XCTAssertTrue(player.isAudioMuted)
        playback.abort()
        await fulfillment(of: [playback.completion], timeout: 5)
    }

    func testTellsWhetherTheDevicePlaysHaptics() {
        XCTAssertEqual(player.supportsHaptics, CHHapticEngine.capabilitiesForHardware().supportsHaptics)
        XCTAssertFalse(player.isHapticsMuted)
        player.isHapticsMuted = true
        XCTAssertEqual(player.isHapticsMuted, player.supportsHaptics)
        player.isHapticsMuted = false
    }

    func testGetsMetadata() async throws {
        let metadata = await getMetadata(of: try hapticFile("haptics 8.192"))

        XCTAssertEqual(metadata?.mediaPaths, [])
        XCTAssertEqual(metadata?.referencesAudio, false)
        XCTAssertEqual(metadata?.referencesVideo, false)
        let duration = try XCTUnwrap(metadata?.duration)
        XCTAssertTrue((8.192...8.3).contains(duration), "Duration \(duration)")
    }

    func testGetsNoMetadataOfFilesThatCantBeRead() async throws {
        let missingPath = try makeTemporaryDirectory().appendingPathComponent("missing.test").path

        let missingMetadata = await getMetadata(of: missingPath)
        let invalidMetadata = await getMetadata(of: try hapticFile("invalid"))

        XCTAssertNil(missingMetadata)
        XCTAssertNil(invalidMetadata)
    }
}
#endif
