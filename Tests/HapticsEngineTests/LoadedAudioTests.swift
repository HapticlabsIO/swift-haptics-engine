@testable import HapticsEngine
import XCTest

final class LoadedAudioTests: XCTestCase {
    /// - Returns: 4 s of audio, played in `clip`
    private func audio(_ clip: MediaClip, linkVolume: Float = 1) -> LoadedAudio {
        LoadedAudio(clip: clip, file: URL(fileURLWithPath: "/a.wav"), linkVolume: linkVolume, fileDuration: 4)
    }

    private func options(seek: TimeInterval = 0, durationScale: Double = 1, audioVolume: Float = 1) -> PlaybackOptions {
        PlaybackOptions(
            haptics: HapticsOptions(seek: seek, amplitudeScale: 1, frequencyOffset: 0, durationScale: durationScale),
            audioVolume: audioVolume
        )
    }

    func testPlaysAllOfTheAudioThroughCoreHapticsFromWhereTheClipStarts() {
        let event = audio(MediaClip(link: "a.mp4", start: 2)).coreHapticsEvent(playing: options(seek: 0.5))

        XCTAssertEqual(event, CoreHapticsAudioEvent(time: 1.5, duration: nil, volume: 1))
    }

    func testPlaysAClipThatStartsWhereThePlaybackDoes() {
        let event = audio(MediaClip(link: "a.mp4", start: 2)).coreHapticsEvent(playing: options(seek: 2))

        XCTAssertEqual(event?.time, 0)
    }

    func testLeavesClipsThatThePlaybackSeeksIntoToOtherPlayers() {
        let event = audio(MediaClip(link: "a.mp4", start: 1)).coreHapticsEvent(playing: options(seek: 1.5))

        XCTAssertNil(event)
    }

    func testLeavesStretchedAudioToOtherPlayers() {
        for durationScale in [0.5, 1.5, 4] {
            XCTAssertNil(audio(MediaClip(link: "a.mp4")).coreHapticsEvent(playing: options(durationScale: durationScale)))
        }
    }

    func testCutsTheAudioOffWhereTheClipEnds() {
        let event = audio(MediaClip(link: "a.mp4", duration: 3)).coreHapticsEvent(playing: options())

        XCTAssertEqual(event?.duration, 3)
    }

    func testPlaysAllOfTheAudioOfClipsAtLeastAsLongAsIt() {
        let event = audio(MediaClip(link: "a.mp4", duration: 4)).coreHapticsEvent(playing: options())

        XCTAssertNotNil(event)
        XCTAssertNil(event?.duration)
    }

    func testMultipliesTheVolumesOfTheLinkTheClipAndThePlayback() {
        let event = audio(MediaClip(link: "a.mp4", volume: 0.5), linkVolume: 0.5).coreHapticsEvent(playing: options(audioVolume: 0.5))

        XCTAssertEqual(event?.volume, 0.125)
    }
}
