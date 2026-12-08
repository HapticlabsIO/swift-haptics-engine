import HapticsEngine
import XCTest

final class HapticContentTests: XCTestCase {
    func testPlaysUntilTheLastEventEnds() {
        let content = HapticContent(patterns: [
            HapticPattern(events: [HapticEvent(kind: .continuous, time: 1, duration: 2)]),
            HapticPattern(events: [HapticEvent(kind: .transient, time: 3.5)]),
        ])

        XCTAssertEqual(content.hapticsDuration, 3.5)
    }

    func testPlaysNoTimeWithoutEvents() {
        XCTAssertEqual(HapticContent().hapticsDuration, 0)
        XCTAssertEqual(HapticPattern(events: []).duration, 0)
    }

    func testClipsKeepTheirValuesWithinTheirRanges() {
        let clip = MediaClip(link: "a.mp4", start: -1, duration: -2, volume: 3)

        XCTAssertEqual(clip.start, 0)
        XCTAssertEqual(clip.duration, 0)
        XCTAssertEqual(clip.volume, 1)
        XCTAssertEqual(MediaClip(link: "a.mp4", start: .nan, duration: .infinity, volume: .nan), MediaClip(link: "a.mp4", start: 0, duration: 0, volume: 1))
    }

    func testClipsPlayAllOfTheirMediaByDefault() {
        let clip = MediaClip(link: "a.mp4")

        XCTAssertEqual(clip.start, 0)
        XCTAssertNil(clip.duration)
        XCTAssertEqual(clip.volume, 1)
    }

    func testControlsAreNeutralAtTheirDefaults() {
        XCTAssertEqual(ControlParameter.hapticIntensity.neutralValue, 1)
        XCTAssertEqual(ControlParameter.hapticIntensity.range, 0...1)
        for parameter in ControlParameter.allCases where parameter != .hapticIntensity {
            XCTAssertEqual(parameter.neutralValue, 0)
            XCTAssertEqual(parameter.range, -1...1)
        }
    }
}
