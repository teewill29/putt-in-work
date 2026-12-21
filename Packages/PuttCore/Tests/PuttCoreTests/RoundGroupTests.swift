import XCTest
@testable import PuttCore

final class RoundGroupTests: XCTestCase {
    private static let course = Course.generated(seed: 21, holes: 3)

    /// A gimme circle bigger than any green: every putt that stays on finishes the hole in 2.
    private func group(_ n: Int) -> RoundGroup { RoundGroup(course: Self.course, players: n, gimmeM: 100) }

    /// A short putt from where the player who's up lies (on the green, so a gimme).
    private func tap(_ g: inout RoundGroup) {
        var r = g.currentRound
        r.play(rollOutSpeedMps: 0.3, launchSpeedMps: 0.4, startLineRad: 0)
        g.currentRound = r
    }

    func testPlayersPuttOutInTurnAndTheHoleEndsWhenAllHaveFinished() {
        var g = group(3)
        XCTAssertEqual(g.playerCount, 3)
        XCTAssertEqual(g.current, 0)
        XCTAssertEqual(g.waiting, [1, 2])
        XCTAssertFalse(g.nextTurn(), "can't hand over before the player who's up has finished")
        tap(&g)
        XCTAssertTrue(g.currentRound.holeDone)
        XCTAssertFalse(g.holeDone)
        XCTAssertEqual(g.next, 1)
        XCTAssertTrue(g.nextTurn())
        XCTAssertEqual(g.current, 1)
        XCTAssertEqual(g.currentRound.strokes, [0], "the next player starts the hole fresh")
        var r = g.currentRound
        r.pickUp()
        g.currentRound = r
        XCTAssertTrue(g.nextTurn())
        XCTAssertEqual(g.current, 2)
        XCTAssertEqual(g.waiting, [])
        tap(&g)
        XCTAssertTrue(g.holeDone)
        XCTAssertNil(g.next)
        XCTAssertFalse(g.nextTurn())
        XCTAssertEqual(g.rounds.map { $0.strokes[0] }, [2, 6, 2])
    }

    func testHonorsBestScoreGoesFirstAndTiesKeepTheirOrder() {
        var g = group(3)
        var r = g.currentRound
        r.pickUp()  // player 0: 6
        g.currentRound = r
        g.nextTurn()
        tap(&g)  // player 1: 2
        g.nextTurn()
        tap(&g)  // player 2: 2
        g.nextHole()
        XCTAssertEqual(g.holeIndex, 1)
        XCTAssertEqual(g.order, [1, 2, 0])
        XCTAssertEqual(g.current, 1)
        XCTAssertTrue(g.rounds.allSatisfy { $0.holeIndex == 1 && !$0.holeDone })
        XCTAssertEqual(g.standings.map(\.toPar), g.rounds.map(\.toPar))
        XCTAssertEqual(g.standings.map(\.played), [1, 1, 1])
    }

    func testSkippingAHoleScoresEveryoneStillOnItAsPickedUp() {
        var g = group(2)
        tap(&g)
        g.nextHole()  // player 1 never putted
        XCTAssertEqual(g.rounds[1].strokes[0], g.rounds[1].maxStrokes)
        XCTAssertEqual(g.order, [0, 1])
        XCTAssertEqual(Scorecard(round: g.rounds[1], distancesM: []).holes[0].pickedUp, true)
    }

    func testFinishesWhenEveryoneHasPlayedTheLastHole() {
        var g = group(2)
        for h in 0..<3 {
            tap(&g)
            g.nextTurn()
            tap(&g)
            XCTAssertTrue(g.holeDone)
            XCTAssertEqual(g.isFinished, h == 2)
            g.nextHole()
        }
        XCTAssertTrue(g.isFinished)
        XCTAssertEqual(g.rounds.map { $0.scorecard.count }, [3, 3])
    }

    func testOnePlayerIsAnOrdinaryRound() {
        var g = group(1)
        XCTAssertEqual(g.waiting, [])
        tap(&g)
        XCTAssertTrue(g.holeDone)
        XCTAssertNil(g.next)
        XCTAssertEqual(RoundGroup(course: Self.course, players: 9).playerCount, RoundGroup.maxPlayers)
    }

    func testGimmeChangesForEveryone() {
        var g = group(3)
        g.setGimme(0.5)
        XCTAssertTrue(g.rounds.allSatisfy { $0.gimmeM == 0.5 })
    }
}
