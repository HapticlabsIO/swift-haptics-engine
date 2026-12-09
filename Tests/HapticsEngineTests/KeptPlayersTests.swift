@testable import HapticsEngine
import XCTest

final class KeptPlayersTests: XCTestCase {
    private struct Players: Equatable {
        var name: String
        var holdsAudio = true
    }

    private struct NoRoom: Error {}

    private var keptPlayers = KeptPlayers<String, Players>(holdsAudio: \.holdsAudio)

    func testTakesThePlayersKeptForAKey() {
        keptPlayers.keep(Players(name: "a"), for: "a")
        keptPlayers.keep(Players(name: "b"), for: "b")

        XCTAssertEqual(takePlayers(of: "a"), Players(name: "a"))
        XCTAssertNil(takePlayers(of: "a"))
        XCTAssertEqual(takePlayers(of: "b"), Players(name: "b"))
    }

    func testKeepsTheFirstPlayersKeptForAKey() {
        XCTAssertTrue(keptPlayers.keep(Players(name: "first"), for: "a"))
        XCTAssertFalse(keptPlayers.keep(Players(name: "second"), for: "a"))

        XCTAssertEqual(takePlayers(of: "a"), Players(name: "first"))
    }

    func testKeepsPlayersThatAreNotWanted() {
        keptPlayers.keep(Players(name: "a"), for: "a")

        XCTAssertNil(keptPlayers.take(for: "a", where: { _ in false }))
        XCTAssertEqual(takePlayers(of: "a"), Players(name: "a"))
    }

    func testReleasesTheOldestPlayersUntilThereIsRoom() throws {
        keptPlayers.keep(Players(name: "a"), for: "a")
        keptPlayers.keep(Players(name: "b"), for: "b")
        keptPlayers.keep(Players(name: "c"), for: "c")
        var attempts = 0

        let made = try keptPlayers.making {
            attempts += 1
            guard attempts == 3 else {
                throw NoRoom()
            }
            return "made"
        }

        XCTAssertEqual(made, "made")
        XCTAssertNil(takePlayers(of: "a"))
        XCTAssertNil(takePlayers(of: "b"))
        XCTAssertEqual(takePlayers(of: "c"), Players(name: "c"))
    }

    func testReleasesPlayersKeptAgainAfterTheOthers() throws {
        keptPlayers.keep(Players(name: "a"), for: "a")
        keptPlayers.keep(Players(name: "b"), for: "b")
        let taken = try XCTUnwrap(takePlayers(of: "a"))
        keptPlayers.keep(taken, for: "a")

        try makeAfterReleasing(1)

        XCTAssertNil(takePlayers(of: "b"))
        XCTAssertEqual(takePlayers(of: "a"), Players(name: "a"))
    }

    func testKeepsPlayersWithoutAudioWhileMakingRoom() throws {
        keptPlayers.keep(Players(name: "a", holdsAudio: false), for: "a")
        keptPlayers.keep(Players(name: "b"), for: "b")

        try makeAfterReleasing(1)

        XCTAssertEqual(takePlayers(of: "a"), Players(name: "a", holdsAudio: false))
        XCTAssertNil(takePlayers(of: "b"))
    }

    func testThrowsOnceNoPlayersWithAudioAreLeft() {
        keptPlayers.keep(Players(name: "a", holdsAudio: false), for: "a")
        keptPlayers.keep(Players(name: "b"), for: "b")

        XCTAssertThrowsError(try keptPlayers.making { () throws -> Void in throw NoRoom() }) {
            XCTAssert($0 is NoRoom)
        }
        XCTAssertEqual(takePlayers(of: "a"), Players(name: "a", holdsAudio: false))
        XCTAssertNil(takePlayers(of: "b"))
    }

    func testReleasesNothingWhenThereIsRoom() {
        keptPlayers.keep(Players(name: "a"), for: "a")

        keptPlayers.making {}

        XCTAssertEqual(takePlayers(of: "a"), Players(name: "a"))
    }

    func testReleasesThePlayersOfTheGivenKeys() {
        keptPlayers.keep(Players(name: "a"), for: "a")
        keptPlayers.keep(Players(name: "b"), for: "b")

        keptPlayers.release { $0 == "a" }

        XCTAssertNil(takePlayers(of: "a"))
        XCTAssertEqual(takePlayers(of: "b"), Players(name: "b"))
    }

    private func takePlayers(of key: String) -> Players? {
        keptPlayers.take(for: key, where: { _ in true })
    }

    /// Makes something for which `count` kept players with audio have to be released.
    private func makeAfterReleasing(_ count: Int) throws {
        var attempts = 0
        try keptPlayers.making {
            attempts += 1
            if attempts <= count {
                throw NoRoom()
            }
        }
    }
}
