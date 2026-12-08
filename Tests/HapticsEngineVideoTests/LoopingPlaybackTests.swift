import Foundation
import HapticsEngine
@testable import HapticsEngineVideo
import XCTest

@MainActor
private final class Member: PlaysAlong {
    var duration: TimeInterval?
    private(set) var starts: [TimeInterval] = []

    func playAlong(_ start: PlaybackStart) {
        starts.append(start.hostTime)
    }

    func rewind() {}
}

/// The rounds a `LoopingPlayback` plays, which the tests start and complete
@MainActor
private final class Rounds {
    final class Round {
        let seek: TimeInterval
        let onStart: @MainActor (PlaybackStart) -> Void
        let completion: @MainActor () -> Void
        var isAborted = false

        init(seek: TimeInterval, onStart: @escaping @MainActor (PlaybackStart) -> Void, completion: @escaping @MainActor () -> Void) {
            self.seek = seek
            self.onStart = onStart
            self.completion = completion
        }
    }

    private(set) var rounds: [Round] = []

    var last: Round {
        rounds[rounds.count - 1]
    }

    func play(seek: TimeInterval, onStart: @escaping @MainActor (PlaybackStart) -> Void, completion: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let round = Round(seek: seek, onStart: onStart, completion: completion)
        rounds.append(round)
        return {
            round.isAborted = true
            completion()
        }
    }
}

@MainActor
final class LoopingPlaybackTests: XCTestCase {
    private let member = Member()
    private let rounds = Rounds()
    private var now: TimeInterval = 100
    private var starts: [TimeInterval] = []
    private var completions = 0
    private var loop: LoopingPlayback!

    override func setUp() async throws {
        loop = LoopingPlayback(
            member: member,
            now: { [unowned self] in now },
            playRound: { [unowned self] in rounds.play(seek: $0, onStart: $1, completion: $2) },
            onStart: { [unowned self] in starts.append($0.hostTime) },
            completion: { [unowned self] in completions += 1 }
        )
    }

    /// Starts the last round at `hostTime`, and completes it `duration` seconds later
    private func playLastRound(from hostTime: TimeInterval, for duration: TimeInterval, mediaRate: Double = 1) {
        rounds.last.onStart(PlaybackStart(hostTime: hostTime, mediaRate: mediaRate))
        now = hostTime + rounds.last.seek + duration
        rounds.last.completion()
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testPlaysTheFirstRoundFromTheSeekAndTheOthersFromTheStart() async {
        loop.play(from: 2)
        playLastRound(from: 98, for: 1)
        playLastRound(from: 101, for: 1)

        XCTAssertEqual(rounds.rounds.map(\.seek), [2, 0, 0])
    }

    func testPlaysTheMemberAlongWithEachRound() async {
        loop.play(from: 0)
        playLastRound(from: 100, for: 1)
        playLastRound(from: 101, for: 1)

        XCTAssertEqual(member.starts, [100, 101])
        XCTAssertEqual(starts, [100, 101])
    }

    func testPlaysTheNextRoundAtOnceIfTheMemberEndedBeforeThePlayback() async {
        member.duration = 0.5
        loop.play(from: 0)

        playLastRound(from: 100, for: 1)

        XCTAssertEqual(rounds.rounds.count, 2)
    }

    func testPlaysTheNextRoundOnceTheMemberEndedIfItEndsAfterThePlayback() async throws {
        member.duration = 1.2
        loop.play(from: 0)

        playLastRound(from: 100, for: 1)
        try await sleep(0.1)
        XCTAssertEqual(rounds.rounds.count, 1)
        try await sleep(0.3)

        XCTAssertEqual(rounds.rounds.count, 2)
        XCTAssertEqual(rounds.last.seek, 0)
    }

    func testMeasuresTheMemberFromWhereTheSoughtRoundWouldHaveStarted() async {
        member.duration = 1.5
        loop.play(from: 1)

        // Started at 100 had it not been sought past, so the member ended at 101.5
        playLastRound(from: 100, for: 1)

        XCTAssertEqual(rounds.rounds.count, 2)
    }

    func testMeasuresTheMemberInTheTimeOfItsMedia() async {
        member.duration = 1.5
        loop.play(from: 0)

        // The media plays twice as fast, so the member ended at 100.75
        playLastRound(from: 100, for: 1, mediaRate: 2)

        XCTAssertEqual(rounds.rounds.count, 2)
    }

    func testWaitsBetweenRoundsInWhichNothingPlays() async throws {
        loop.play(from: 0)

        playLastRound(from: 100, for: 0)
        XCTAssertEqual(rounds.rounds.count, 1)
        try await sleep(LoopingPlayback.minimumRoundDuration + 0.2)

        XCTAssertEqual(rounds.rounds.count, 2)
    }

    func testPlaysTheNextRoundOnceForARoundThatCompletesAtOnce() async {
        var completeAtOnce = true
        loop = LoopingPlayback(
            member: member,
            now: { [unowned self] in now },
            playRound: { [unowned self] seek, onStart, completion in
                let abort = rounds.play(seek: seek, onStart: onStart, completion: completion)
                if completeAtOnce {
                    completeAtOnce = false
                    onStart(PlaybackStart(hostTime: 99, mediaRate: 1))
                    completion()
                }
                return abort
            },
            onStart: { _ in },
            completion: { [unowned self] in completions += 1 }
        )

        loop.play(from: 0)
        loop.abort()

        XCTAssertEqual(rounds.rounds.count, 2)
        XCTAssertEqual(rounds.rounds.map(\.isAborted), [false, true])
        XCTAssertEqual(completions, 1)
    }

    func testAbortingAbortsTheRoundAndCompletesOnce() async {
        loop.play(from: 0)
        rounds.last.onStart(PlaybackStart(hostTime: 100, mediaRate: 1))

        loop.abort()
        loop.abort()

        XCTAssertTrue(rounds.last.isAborted)
        XCTAssertEqual(rounds.rounds.count, 1)
        XCTAssertEqual(completions, 1)
    }

    func testAbortingWhileWaitingForTheMemberPlaysNoMoreRounds() async throws {
        member.duration = 1.2
        loop.play(from: 0)
        playLastRound(from: 100, for: 1)

        loop.abort()
        try await sleep(0.4)

        XCTAssertEqual(rounds.rounds.count, 1)
        XCTAssertEqual(completions, 1)
    }

    func testLeavesTheMemberAsItIsOnceAborted() async {
        loop.play(from: 0)
        rounds.last.onStart(PlaybackStart(hostTime: 100, mediaRate: 1))

        loop.abort()

        XCTAssertEqual(member.starts, [100])
    }
}
