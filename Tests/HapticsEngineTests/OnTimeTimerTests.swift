import Dispatch
import HapticsEngine
import XCTest

@MainActor
final class OnTimeTimerTests: XCTestCase {
    private func sleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// - Returns: Seconds since `start`
    private func seconds(since start: DispatchTime) -> TimeInterval {
        TimeInterval(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
    }

    func testRunsTheActionOnceTheDelayPassed() async throws {
        let start = DispatchTime.now()
        var runAfter: TimeInterval?
        let timer = OnTimeTimer(after: 0.5) { runAfter = self.seconds(since: start) }

        try await sleep(0.1)
        XCTAssertNil(runAfter)
        try await sleep(0.6)
        let delay = try XCTUnwrap(runAfter)
        XCTAssertGreaterThanOrEqual(delay, 0.5)
        XCTAssertLessThan(delay, 0.58)
        withExtendedLifetime(timer) {}
    }

    func testRunsTheActionRightAwayWithoutADelay() async throws {
        var runs = 0
        let timer = OnTimeTimer(after: -1) { runs += 1 }

        try await sleep(0.1)
        XCTAssertEqual(runs, 1)
        withExtendedLifetime(timer) {}
    }

    func testDoesntRunTheActionOnceCancelled() async throws {
        var runs = 0
        let timer = OnTimeTimer(after: 0.1) { runs += 1 }

        timer.cancel()
        try await sleep(0.2)
        XCTAssertEqual(runs, 0)
    }

    func testDoesntRunTheActionOnceReleased() async throws {
        var runs = 0
        _ = OnTimeTimer(after: 0.1) { runs += 1 }

        try await sleep(0.2)
        XCTAssertEqual(runs, 0)
    }
}
