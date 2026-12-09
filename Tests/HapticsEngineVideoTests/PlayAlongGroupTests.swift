import HapticsEngine
import HapticsEngineVideo
import XCTest

@MainActor
private final class Member: PlaysAlong {
    private(set) var calls: [String] = []

    func playAlong(_ start: PlaybackStart) {
        calls.append("playAlong \(start.hostTime)")
    }

    func rewind() {
        calls.append("rewind")
    }
}

@MainActor
final class PlayAlongGroupTests: XCTestCase {
    private let group = PlayAlongGroup()
    private let member = Member()

    func testPlaysMembersAlongWithPlaybacks() async {
        group.add(member)

        _ = group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))

        XCTAssertEqual(member.calls, ["playAlong 1.0"])
    }

    func testRewindsMembersOnceThePlaybackEnded() async {
        group.add(member)
        let end = group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))

        end()

        XCTAssertEqual(member.calls, ["playAlong 1.0", "rewind"])
    }

    func testKeepsPlayingAlongWithALaterPlaybackWhenAnEarlierOneEnds() async {
        group.add(member)
        let endEarlier = group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))
        _ = group.playAlong(PlaybackStart(hostTime: 2, mediaRate: 1))

        endEarlier()

        XCTAssertEqual(member.calls, ["playAlong 1.0", "playAlong 2.0"])
    }

    func testJoinsMembersAddedWhileAPlaybackPlays() async {
        _ = group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))

        group.add(member)

        XCTAssertEqual(member.calls, ["playAlong 1.0"])
    }

    func testLeavesMembersAddedAfterThePlaybackEndedAtTheStart() async {
        group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))()

        group.add(member)

        XCTAssertEqual(member.calls, [])
    }

    func testAddsMembersOnce() async {
        group.add(member)
        group.add(member)

        _ = group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))

        XCTAssertEqual(member.calls, ["playAlong 1.0"])
    }

    func testLeavesRemovedMembersAlone() async {
        group.add(member)
        group.remove(member)

        _ = group.playAlong(PlaybackStart(hostTime: 1, mediaRate: 1))

        XCTAssertEqual(member.calls, [])
    }
}
