#if canImport(CoreHaptics)
import CoreHaptics
@testable import HapticsEngine
import XCTest

final class CoreHapticsPatternTests: XCTestCase {
    private let pattern = HapticPattern(
        events: [
            HapticEvent(kind: .continuous, time: 0, duration: 1, intensity: 0.5, sharpness: 0.3, attackTime: 0.1, decayTime: 0.2, releaseTime: 0.3, isSustained: false),
            HapticEvent(kind: .transient, time: 1.5, intensity: 1, sharpness: 0.7),
        ],
        parameterCurves: [ParameterCurve(parameter: .hapticIntensity, time: 0, controlPoints: [ControlPoint(time: 0, value: 0.5), ControlPoint(time: 1, value: 1)])],
        dynamicParameters: [DynamicParameter(parameter: .hapticSharpness, time: 0.5, value: -0.2)]
    )

    func testMakesCoreHapticsPatternsWithEventsCurvesAndParameters() throws {
        let coreHapticsPattern = try pattern.coreHapticsPattern()

        if #available(iOS 16, macOS 13, *) {
            XCTAssertGreaterThanOrEqual(coreHapticsPattern.duration, 1.5)
        }
    }

    func testKeepsValuesWithinTheirRangesForCoreHaptics() throws {
        let outOfRange = HapticPattern(
            events: [HapticEvent(kind: .continuous, time: -1, duration: 40, intensity: 2, sharpness: -1, attackTime: 3)],
            parameterCurves: [ParameterCurve(parameter: .hapticIntensity, time: 0, controlPoints: [ControlPoint(time: 0, value: 7)])],
            dynamicParameters: [DynamicParameter(parameter: .hapticSharpness, time: 0, value: -5)]
        )

        XCTAssertNoThrow(try outOfRange.coreHapticsPattern())
    }

    func testTellsHowLongCoreHapticsPlaysPatterns() throws {
        guard #available(iOS 16, macOS 13, *) else {
            throw XCTSkip("Core Haptics tells the duration of patterns from iOS 16 and macOS 13 on")
        }

        let duration = try XCTUnwrap(coreHapticsDuration(of: [pattern, HapticPattern(events: [HapticEvent(kind: .transient, time: 3)])]))

        XCTAssertGreaterThanOrEqual(duration, 3)
        XCTAssertEqual(coreHapticsDuration(of: []), 0)
    }
}
#endif
