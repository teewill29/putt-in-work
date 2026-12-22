import XCTest
@testable import PuttCore

final class RoundGroupTests: XCTestCase {
    private static let course = Course.generated(seed: 21, holes: 3)

    /// No gimmes: holes only end by holing or picking up.
    private func group(_ n: Int, gimmeM: Double = 0) -> RoundGroup { RoundGroup(course: Self.course, players: n, gimmeM: gimmeM) }

    /// The player who's up putts `fraction` of the way to the cup, straight at it, on a flat
    /// stand-in: the putt is played for real on the green, so only the order matters here.
    private func putt(_ g: inout RoundGroup, rollOut v: Double) {
        var r = g.currentRound
        r.play(rollOutSpeedMps: v, launchSpeedMps: v * 1.3, startLineRad: 0)
        g.currentRound = r
    }

    private func pickUp(_ g: inout RoundGroup) {
        var r = g.currentRound
        r.pickUp()
        g.currentRound = r
    }

    func testEveryoneHitsTheFirstPuttInHonorsThenTheFarthestBallGoes() {
        var g = group(3)
        XCTAssertEqual(g.current, 0)
        XCTAssertEqual(g.nextUp, 0)
        putt(&g, rollOut: 0.3)  // well short
        XCTAssertEqual(g.nextUp, 1, "second in honors hits his first putt next, even though player 0 is away")
        XCTAssertTrue(g.advance())
        putt(&g, rollOut: 0.6)
        XCTAssertTrue(g.advance())
        XCTAssertEqual(g.current, 2)
        putt(&g, rollOut: 0.45)
        // Everyone has putted once: farthest from the cup is next.
        let dist = g.rounds.map(\.distanceToCupM)
        let away = (0..<3).max { dist[$0] < dist[$1] }!
        XCTAssertEqual(g.nextUp, away)
        g.advance()
        XCTAssertEqual(g.current, away)
        XCTAssertEqual(Set(g.otherBalls.map(\.player)), Set([0, 1, 2]).subtracting([away]))
    }

    func testStillAwayPuttsAgain() {
        var g = group(2)
        putt(&g, rollOut: 0.2)
        g.advance()
        putt(&g, rollOut: 0.7)
        g.advance()
        let far = g.rounds[0].distanceToCupM > g.rounds[1].distanceToCupM ? 0 : 1
        XCTAssertEqual(g.current, far)
        putt(&g, rollOut: 0.05)  // a tiny tap: still away
        XCTAssertFalse(g.advance(), "the same player goes again")
        XCTAssertEqual(g.current, far)
    }

    func testFinishedPlayersDropOutAndTheHoleEndsWhenAllHaveFinished() {
        var g = group(2)
        pickUp(&g)
        XCTAssertEqual(g.nextUp, 1)
        g.advance()
        XCTAssertTrue(g.otherBalls.isEmpty, "a picked-up ball isn't on the green")
        pickUp(&g)
        XCTAssertTrue(g.holeDone)
        XCTAssertNil(g.nextUp)
        XCTAssertFalse(g.advance())
    }

    func testHonorsLowestScoreFirstAndATieKeepsThePreviousHolder() {
        var g = group(3, gimmeM: 100)  // every putt that stays on the green is a gimme: 2
        pickUp(&g)  // player 0: 6
        g.advance()
        putt(&g, rollOut: 0.3)  // player 1: 2
        g.advance()
        putt(&g, rollOut: 0.3)  // player 2: 2
        XCTAssertTrue(g.holeDone)
        g.nextHole()
        XCTAssertEqual(g.order, [1, 2, 0])
        XCTAssertEqual(g.current, 1)
        // Hole 2: player 2 and player 1 tie, player 0 is best.
        putt(&g, rollOut: 0.3); g.advance()   // 1: 2
        putt(&g, rollOut: 0.3); g.advance()   // 2: 2
        XCTAssertEqual(g.current, 0)
        var r = g.currentRound
        XCTAssertNotNil(r.play(rollOutSpeedMps: 0.3, launchSpeedMps: 0.4, startLineRad: 0))
        g.currentRound = r
        XCTAssertTrue(g.holeDone)
        g.nextHole()
        XCTAssertEqual(g.order, [1, 2, 0], "all tied on 2: the honors order stays as it was")
        XCTAssertEqual(g.standings.map(\.played), [2, 2, 2])
    }

    func testSkippingAHoleScoresEveryoneStillOnItAsPickedUp() {
        var g = group(2)
        putt(&g, rollOut: 0.3)
        g.nextHole()
        XCTAssertEqual(g.rounds.map { $0.strokes[0] }, [6, 6])
        XCTAssertEqual(Scorecard(round: g.rounds[1], distancesM: []).holes[0].pickedUp, true)
    }

    func testFinishesWhenEveryoneHasPlayedTheLastHole() {
        var g = group(2)
        for h in 0..<3 {
            pickUp(&g)
            g.advance()
            pickUp(&g)
            XCTAssertTrue(g.holeDone)
            XCTAssertEqual(g.isFinished, h == 2)
            g.nextHole()
        }
        XCTAssertTrue(g.isFinished)
        XCTAssertEqual(g.rounds.map { $0.scorecard.count }, [3, 3])
    }

    func testOnePlayerIsAnOrdinaryRound() {
        var g = group(1)
        putt(&g, rollOut: 0.3)
        XCTAssertEqual(g.nextUp, 0)
        XCTAssertFalse(g.advance())
        XCTAssertTrue(g.otherBalls.isEmpty)
        XCTAssertEqual(RoundGroup(course: Self.course, players: 9).playerCount, RoundGroup.maxPlayers)
    }

    func testGimmeChangesForEveryone() {
        var g = group(3)
        g.setGimme(0.5)
        XCTAssertTrue(g.rounds.allSatisfy { $0.gimmeM == 0.5 })
    }
}
