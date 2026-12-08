import HapticsEngine
import XCTest

final class PlaybackStartTests: XCTestCase {
    func testIsAtTheTimeSinceItsStartInTheMedia() {
        XCTAssertEqual(PlaybackStart(hostTime: 10, mediaRate: 1).mediaPosition(atHostTime: 10.25), 0.25)
    }

    func testMovesThroughTheMediaAsFastAsTheMediaPlays() {
        XCTAssertEqual(PlaybackStart(hostTime: 10, mediaRate: 2).mediaPosition(atHostTime: 10.25), 0.5)
    }

    func testIsBeforeTheMediaBeforeItsStart() {
        XCTAssertEqual(PlaybackStart(hostTime: 10, mediaRate: 1).mediaPosition(atHostTime: 9.5), -0.5)
    }
}
