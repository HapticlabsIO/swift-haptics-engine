@testable import HapticsEngine
import XCTest

final class HapticPatternPlayingTests: XCTestCase {
    private func continuous(_ time: Double, _ duration: Double, intensity: Double = 1, sharpness: Double = 0.5, attackTime: Double = 0) -> HapticEvent {
        HapticEvent(kind: .continuous, time: time, duration: duration, intensity: intensity, sharpness: sharpness, attackTime: attackTime)
    }

    private func transient(_ time: Double, intensity: Double = 1, sharpness: Double = 0.5) -> HapticEvent {
        HapticEvent(kind: .transient, time: time, intensity: intensity, sharpness: sharpness)
    }

    private func curve(_ parameter: ControlParameter, _ time: Double, _ points: [(Double, Double)]) -> ParameterCurve {
        ParameterCurve(parameter: parameter, time: time, controlPoints: points.map { ControlPoint(time: $0.0, value: $0.1) })
    }

    private func parameter(_ parameter: ControlParameter, _ time: Double, _ value: Double) -> DynamicParameter {
        DynamicParameter(parameter: parameter, time: time, value: value)
    }

    private func options(
        seek: Double = 0,
        amplitudeScale: Double = 1,
        frequencyOffset: Double = 0,
        durationScale: Double = 1
    ) -> HapticsOptions {
        HapticsOptions(seek: seek, amplitudeScale: amplitudeScale, frequencyOffset: frequencyOffset, durationScale: durationScale)
    }

    func testPlaysUnscaledPatternsFromTheStartAsTheyAre() {
        let pattern = HapticPattern(
            events: [continuous(0, 1, intensity: 0.5), transient(2)],
            parameterCurves: [curve(.hapticIntensity, 0, [(0, 0.5), (1, 1)])],
            dynamicParameters: [parameter(.hapticSharpness, 1, 0.2)]
        )

        XCTAssertEqual(pattern.playing(.fromTheStart), pattern)
    }

    func testScalesIntensitiesDownThroughTheEvents() {
        let pattern = HapticPattern(
            events: [continuous(0, 1, intensity: 0.8), transient(2, intensity: 0.5)],
            parameterCurves: [curve(.hapticIntensity, 0, [(0, 0.5), (1, 1)])],
            dynamicParameters: [parameter(.hapticIntensity, 2, 0.3)]
        )

        let played = pattern.playing(options(amplitudeScale: 0.5))

        XCTAssertEqual(played.events.map(\.intensity), [0.4, 0.25])
        XCTAssertEqual(played.parameterCurves, pattern.parameterCurves)
        XCTAssertEqual(played.dynamicParameters, pattern.dynamicParameters)
    }

    func testScalesIntensitiesUpThroughTheEventsAndTheControlUpToFullScale() {
        let pattern = HapticPattern(
            events: [continuous(0, 1, intensity: 0.4), transient(2, intensity: 0.8)],
            parameterCurves: [curve(.hapticIntensity, 0, [(0, 0.3), (1, 1)])],
            dynamicParameters: [parameter(.hapticIntensity, 2, 0.2)]
        )

        let played = pattern.playing(options(amplitudeScale: 2))

        XCTAssertEqual(played.events.map(\.intensity), [0.8, 1])
        XCTAssertEqual(played.parameterCurves, [curve(.hapticIntensity, 0, [(0, 0.6), (1, 1)])])
        XCTAssertEqual(played.dynamicParameters, [parameter(.hapticIntensity, 2, 0.4)])
    }

    func testOffsetsTheSharpnessThroughTheControlAndTheTransients() {
        let pattern = HapticPattern(
            events: [continuous(0, 1, sharpness: 0.5), transient(2, sharpness: 0.5)],
            parameterCurves: [curve(.hapticSharpness, 1, [(0, 0.2), (1, 0.9)])],
            dynamicParameters: [parameter(.hapticSharpness, 3, -1)]
        )

        let played = pattern.playing(options(frequencyOffset: 0.2))

        XCTAssertEqual(played.events.map(\.sharpness), [0.5, 0.7])
        XCTAssertEqual(played.parameterCurves, [curve(.hapticSharpness, 1, [(0, 0.4), (1, 1)])])
        // Where nothing sets the control, the offset does
        XCTAssertEqual(played.dynamicParameters, [parameter(.hapticSharpness, 3, -0.8), parameter(.hapticSharpness, 0, 0.2)])
    }

    func testLeavesControlsSetFromTheStartToCarryTheOffset() {
        let pattern = HapticPattern(events: [continuous(0, 1)], parameterCurves: [curve(.hapticSharpness, 0, [(0, 0.25), (1, 0.75)])])

        let played = pattern.playing(options(frequencyOffset: -0.5))

        XCTAssertEqual(played.parameterCurves, [curve(.hapticSharpness, 0, [(0, -0.25), (1, 0.25)])])
        XCTAssertEqual(played.dynamicParameters, [])
    }

    func testKeepsTheSharpnessOfTransientsWithinItsRange() {
        let pattern = HapticPattern(events: [transient(0, sharpness: 0.75), transient(1, sharpness: 0.25)])

        XCTAssertEqual(pattern.playing(options(frequencyOffset: 0.5)).events.map(\.sharpness), [1, 0.75])
        XCTAssertEqual(pattern.playing(options(frequencyOffset: -0.5)).events.map(\.sharpness), [0.25, 0])
    }

    func testStretchesTimesByTheDurationScale() {
        let pattern = HapticPattern(
            events: [continuous(1, 2), transient(4)],
            parameterCurves: [curve(.hapticIntensity, 0.5, [(0, 1), (1, 0.5)])],
            dynamicParameters: [parameter(.hapticAttackTime, 1, 0.5)]
        )

        let played = pattern.playing(options(durationScale: 2))

        XCTAssertEqual(played.events, [continuous(2, 4), transient(8)])
        XCTAssertEqual(played.parameterCurves, [curve(.hapticIntensity, 1, [(0, 1), (2, 0.5)])])
        XCTAssertEqual(played.dynamicParameters, [parameter(.hapticAttackTime, 2, 0.5)])
    }

    func testEndsContinuousEventsWhereCoreHapticsDoes() {
        let played = HapticPattern(events: [continuous(0, 20)]).playing(options(durationScale: 2))

        XCTAssertEqual(played.events.map(\.duration), [maxContinuousEventDuration])
    }

    func testSeeksPastTransientsAndIntoContinuousEvents() {
        let pattern = HapticPattern(events: [
            transient(1),
            transient(3),
            continuous(0, 4, attackTime: 0.5),
            continuous(0, 1, attackTime: 0.5),
            continuous(2.5, 1, attackTime: 0.5),
        ])

        let played = pattern.playing(options(seek: 2))

        XCTAssertEqual(played.events, [
            transient(1),
            continuous(0, 2, attackTime: 0),
            continuous(0.5, 1, attackTime: 0.5),
        ])
    }

    func testSeeksIntoCurves() {
        let pattern = HapticPattern(events: [continuous(0, 4)], parameterCurves: [curve(.hapticIntensity, 0, [(0, 0), (2, 1), (4, 0)])])

        XCTAssertEqual(pattern.playing(options(seek: 1)).parameterCurves, [curve(.hapticIntensity, 0, [(0, 0.5), (1, 1), (3, 0)])])
        XCTAssertEqual(pattern.playing(options(seek: 3)).parameterCurves, [curve(.hapticIntensity, 0, [(0, 0.5), (1, 0)])])
        XCTAssertEqual(pattern.playing(options(seek: 3)).dynamicParameters, [])
    }

    func testSeeksPastChangesKeepingWhereTheyLeftTheControls() {
        let pattern = HapticPattern(
            events: [continuous(0, 4)],
            parameterCurves: [curve(.hapticIntensity, 0, [(0, 0), (1, 0.6)])],
            dynamicParameters: [parameter(.hapticSharpness, 0.5, 0.3)]
        )

        let played = pattern.playing(options(seek: 2))

        XCTAssertEqual(played.parameterCurves, [])
        XCTAssertEqual(played.dynamicParameters, [parameter(.hapticIntensity, 0, 0.6), parameter(.hapticSharpness, 0, 0.3)])
    }

    func testTheLatestChangeBeforeTheSeekOverridesEarlierOnes() {
        let pattern = HapticPattern(
            events: [continuous(0, 4)],
            parameterCurves: [curve(.hapticIntensity, 0, [(0, 0), (4, 1)])],
            dynamicParameters: [parameter(.hapticIntensity, 1, 0.9)]
        )

        let played = pattern.playing(options(seek: 2))

        XCTAssertEqual(played.parameterCurves, [])
        XCTAssertEqual(played.dynamicParameters, [parameter(.hapticIntensity, 0, 0.9)])
    }

    func testShiftsChangesAfterTheSeek() {
        let pattern = HapticPattern(
            events: [continuous(0, 4)],
            parameterCurves: [curve(.hapticIntensity, 3, [(0, 1), (1, 0)])],
            dynamicParameters: [parameter(.hapticSharpness, 3, 0.5)]
        )

        let played = pattern.playing(options(seek: 1))

        XCTAssertEqual(played.parameterCurves, [curve(.hapticIntensity, 2, [(0, 1), (1, 0)])])
        XCTAssertEqual(played.dynamicParameters, [parameter(.hapticSharpness, 2, 0.5)])
    }

    func testSeekingAtAJumpTakesTheValueAfterIt() {
        let pattern = HapticPattern(events: [continuous(0, 4)], parameterCurves: [curve(.hapticIntensity, 0, [(0, 0), (1, 0), (1, 1), (2, 1)])])

        XCTAssertEqual(pattern.playing(options(seek: 1)).parameterCurves, [curve(.hapticIntensity, 0, [(0, 1), (1, 1)])])
    }

    func testSeeksInTheStretchedTime() {
        let pattern = HapticPattern(events: [continuous(1, 1), transient(1)])

        let played = pattern.playing(options(seek: 2, durationScale: 2))

        XCTAssertEqual(played.events, [continuous(0, 2), transient(0)])
    }
}
