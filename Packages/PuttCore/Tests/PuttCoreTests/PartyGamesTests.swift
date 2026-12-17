import XCTest
@testable import PuttCore

final class CirclesGameTests: XCTestCase {
    func testPointsByRing() {
        XCTAssertEqual(CirclesGame.points(holed: true, leaveM: 0), 5)
        XCTAssertEqual(CirclesGame.points(holed: false, leaveM: Units.meters(fromFeet: 0.9)), 3)
        XCTAssertEqual(CirclesGame.points(holed: false, leaveM: Units.meters(fromFeet: 1.0)), 3)
        XCTAssertEqual(CirclesGame.points(holed: false, leaveM: Units.meters(fromFeet: 2.5)), 2)
        XCTAssertEqual(CirclesGame.points(holed: false, leaveM: Units.meters(fromFeet: 4.9)), 1)
        XCTAssertEqual(CirclesGame.points(holed: false, leaveM: Units.meters(fromFeet: 5.1)), 0)
    }

    func testStationsAndTotals() {
        var g = CirclesGame()
        XCTAssertEqual(g.totalPutts, 15)
        XCTAssertEqual(g.maxPoints, 75)
        XCTAssertEqual(Units.feet(fromMeters: g.currentTargetM), 10, accuracy: 1e-9)
        for _ in 0..<3 { g.record(holed: false, leaveM: Units.meters(fromFeet: 2)) }
        XCTAssertEqual(g.station, 1)
        XCTAssertEqual(Units.feet(fromMeters: g.currentTargetM), 15, accuracy: 1e-9)
        for _ in 0..<12 { g.record(holed: true, leaveM: 0) }
        XCTAssertTrue(g.isFinished)
        XCTAssertNil(g.record(holed: true, leaveM: 0))
        XCTAssertEqual(g.points, 3 * 2 + 12 * 5)
        XCTAssertEqual(g.made, 12)
        XCTAssertEqual(g.stationTotals.map(\.points), [6, 15, 15, 15, 15])
    }

    func testStrokesGainedFavorsLongerStations() {
        let b = PuttingBaseline.pgaTour
        let leave = Units.meters(fromFeet: 2)
        let short = CirclesGame.strokesGained(fromM: Units.meters(fromFeet: 10), holed: false, leaveM: leave, baseline: b)
        let long = CirclesGame.strokesGained(fromM: Units.meters(fromFeet: 30), holed: false, leaveM: leave, baseline: b)
        XCTAssertGreaterThan(long, short)
        // Holed from 10 ft: gains expected(10 ft) − 1.
        let holed = CirclesGame.strokesGained(fromM: Units.meters(fromFeet: 10), holed: true, leaveM: 0, baseline: b)
        XCTAssertEqual(holed, b.expectedPutts(fromM: Units.meters(fromFeet: 10)) - 1, accuracy: 1e-12)
    }
}

final class TicTacToeTests: XCTestCase {
    func testGridGeometry() {
        let g = TicTacToe(nearFt: 10, squareFt: 2)
        // Near left square: 10–12 ft out, 1–3 ft left.
        XCTAssertEqual(g.square(at: Vec2(Units.meters(fromFeet: 11), Units.meters(fromFeet: 2))), 0)
        XCTAssertEqual(g.square(at: Vec2(Units.meters(fromFeet: 13), 0)), 4)
        XCTAssertEqual(g.square(at: Vec2(Units.meters(fromFeet: 15.9), Units.meters(fromFeet: -2.9))), 8)
        XCTAssertNil(g.square(at: Vec2(Units.meters(fromFeet: 9.9), 0)))
        XCTAssertNil(g.square(at: Vec2(Units.meters(fromFeet: 16.1), 0)))
        XCTAssertNil(g.square(at: Vec2(Units.meters(fromFeet: 13), Units.meters(fromFeet: 3.1))))
        for i in 0..<9 { XCTAssertEqual(g.square(at: g.center(of: i)), i) }
        XCTAssertEqual(Units.feet(fromMeters: g.farM), 16, accuracy: 1e-9)
    }

    func testTurnsMarksAndWin() {
        var g = TicTacToe()
        XCTAssertEqual(g.play(restingAt: g.center(of: 4)), .marked(square: 4))  // X
        XCTAssertEqual(g.turn, 1)
        XCTAssertEqual(g.play(restingAt: g.center(of: 4)), .alreadyTaken(square: 4))  // O, no mark
        XCTAssertEqual(g.play(restingAt: Vec2(1, 0)), .missed)  // X short of the grid
        XCTAssertEqual(g.play(restingAt: g.center(of: 0)), .marked(square: 0))  // O
        g.play(restingAt: g.center(of: 1))  // X
        g.play(restingAt: g.center(of: 2))  // O
        XCTAssertNil(g.winner)
        g.play(restingAt: g.center(of: 7))  // X: 1-4-7
        XCTAssertEqual(g.winner, 0)
        XCTAssertEqual(g.winningLine, [1, 4, 7])
        XCTAssertTrue(g.isOver)
        XCTAssertEqual(g.play(restingAt: g.center(of: 8)), .missed)
    }

    func testDraw() {
        var g = TicTacToe()
        // X O X / X O O / O X X  (row by row from the near left): no line.
        for s in [0, 1, 2, 4, 3, 5, 7, 6, 8] { g.play(restingAt: g.center(of: s)) }
        XCTAssertNil(g.winner)
        XCTAssertTrue(g.isDraw)
    }
}

final class CupPongTests: XCTestCase {
    /// The roll numbers the cups still standing; the cup that comes off is the one it dropped in.
    func testHoledLiveCupTakesOffThatCup() {
        var g = CupPong()
        XCTAssertEqual(g.play(holedLiveCup: 0), .sank(cup: 0))
        // Cup 0 is gone: the live list now starts at rack cup 1.
        XCTAssertEqual(g.liveCups.first?.index, 1)
        let target = g.liveCups[4]
        XCTAssertEqual(g.play(holedLiveCup: 4), .sank(cup: target.index))
        XCTAssertFalse(g.cups[0][target.index])
        XCTAssertEqual(g.cupsLeft(0), 8)
        // Every cup still on the rack is one nobody sank.
        XCTAssertEqual(g.cups[0].indices.filter { !g.cups[0][$0] }, [0, target.index])
        // Out of range = a miss, nothing comes off.
        var h = CupPong()
        XCTAssertEqual(h.play(holedLiveCup: 12), .missed)
        XCTAssertEqual(h.cupsLeft(0), 10)
    }

    func testRackLayout() {
        let pos = CupPong.cupPositions(rows: 4, frontM: 3, spacingM: 0.3)
        XCTAssertEqual(pos.count, 10)
        XCTAssertEqual(pos[0], Vec2(3, 0))
        // Cups never overlap and leave room for a ball between them.
        for i in pos.indices {
            for j in pos.indices where j > i {
                XCTAssertGreaterThan((pos[i] - pos[j]).length, 2 * Cup.radiusM + Ball.diameterM)
            }
        }
    }

    func testTurnsBallsBackRebuttalAndWin() {
        var g = CupPong()
        g.play(holedCup: 0)
        g.play(holedCup: 1)
        XCTAssertTrue(g.ballsBack)
        XCTAssertEqual(g.turn, 0)
        g.play(holedCup: nil)
        g.play(holedCup: nil)
        XCTAssertEqual(g.turn, 1)
        XCTAssertEqual(g.play(holedCup: 1), .sank(cup: 1))
        XCTAssertEqual(g.play(holedCup: 1), .missed, "a cup already gone doesn't count")
        XCTAssertEqual(g.turn, 0)
        XCTAssertEqual(g.cupsLeft(0), 8)
        XCTAssertEqual(g.cupsLeft(1), 9)
        // Player 0 clears: player 1 gets a rebuttal and misses.
        for c in 2..<10 { g.play(holedCup: c) }
        XCTAssertEqual(g.phase, .rebuttal)
        XCTAssertEqual(g.turn, 1)
        g.play(holedCup: 0)
        XCTAssertEqual(g.phase, .rebuttal)
        g.play(holedCup: nil)
        XCTAssertEqual(g.winner, 0)
    }

    func testRebuttalClearsIntoOvertime() {
        var g = CupPong()
        for c in 0..<10 { g.play(holedCup: c) }  // balls back all the way
        XCTAssertEqual(g.phase, .rebuttal)
        for c in 0..<10 { g.play(holedCup: c) }
        XCTAssertTrue(g.overtime)
        XCTAssertEqual(g.phase, .playing)
        XCTAssertEqual(g.cupsLeft(0), 3)
        XCTAssertEqual(g.cupsLeft(1), 3)
        XCTAssertEqual(g.turn, 0)
        g.play(holedCup: nil); g.play(holedCup: nil)
        for c in 0..<3 { g.play(holedCup: c) }  // player 1 clears: no rebuttal for the first player
        XCTAssertEqual(g.winner, 1)
    }

    /// The rack's spacing (CupPong.defaultSpacingFt): a decent amateur (start line SD 1.5°, pace
    /// SD 12 %) aiming at a random cup with pace to finish a foot past it should make about half
    /// his putts at a full rack from 10 ft (a 10-cup rack takes 20-odd putts), fewer from
    /// farther, and more than at a single cup.
    func testFullRackMakeRate() {
        let sim = RollSimulator(sampleIntervalSec: 0.05, maxDurationSec: 20)
        let surface = FlatSurface(stimpFt: 10)
        let roll = FlatRoll(stimpFt: 10)
        var rng = SplitMix64(seed: 7)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        func gauss() -> Double {
            let u1 = max(1e-12, unit()), u2 = unit()
            return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
        }
        func rate(frontFt: Double, spacingFt: Double, oneCup: Bool) -> Double {
            let cups = oneCup ? [Vec2(Units.meters(fromFeet: frontFt), 0)]
                : CupPong.cupPositions(rows: 4, frontM: Units.meters(fromFeet: frontFt), spacingM: Units.meters(fromFeet: spacingFt))
            var made = 0
            let n = 400
            for _ in 0..<n {
                let target = cups[Int(unit() * Double(cups.count)) % cups.count]
                let dist = target.length + Units.meters(fromFeet: 1)
                let v = roll.launchSpeedMps(forDistanceM: dist * (1 + 0.12 * gauss()))
                let dir = atan2(target.y, target.x) + 1.5 * Double.pi / 180 * gauss()
                if sim.simulate(on: surface, from: .zero, launchSpeedMps: v, directionRad: dir, cups: cups).outcome == .holed {
                    made += 1
                }
            }
            return Double(made) / Double(n)
        }
        let rack10 = rate(frontFt: 10, spacingFt: CupPong.defaultSpacingFt, oneCup: false)
        let rack20 = rate(frontFt: 20, spacingFt: CupPong.defaultSpacingFt, oneCup: false)
        let rack30 = rate(frontFt: 30, spacingFt: CupPong.defaultSpacingFt, oneCup: false)
        let one10 = rate(frontFt: 10, spacingFt: 1, oneCup: true)
        print(String(format: "cup pong make rate: rack 10 ft %.2f, 20 ft %.2f, 30 ft %.2f; one cup 10 ft %.2f",
                     rack10, rack20, rack30, one10))
        XCTAssertGreaterThan(rack10, one10)
        XCTAssertGreaterThan(rack10, 0.3)
        XCTAssertLessThan(rack10, 0.65)
        XCTAssertLessThan(rack30, rack10)
    }

    func testMultiCupRollDropsInTheRightCup() {
        let sim = RollSimulator()
        let surface = FlatSurface(stimpFt: 10)
        let cups = [Vec2(2, 0.5), Vec2(3, 0)]
        let v = FlatRoll(stimpFt: 10).launchSpeedMps(forDistanceM: 3.2)
        let r = sim.simulate(on: surface, from: .zero, launchSpeedMps: v, directionRad: 0, cups: cups)
        XCTAssertEqual(r.outcome, .holed)
        XCTAssertEqual(r.cupIndex, 1)
        // The single-cup call still reports which (the only one).
        let one = sim.simulate(on: surface, from: .zero, launchSpeedMps: v, directionRad: 0, cup: Vec2(3, 0))
        XCTAssertEqual(one.cupIndex, 0)
    }
}

final class DartsTests: XCTestCase {
    func testBoardSegments() {
        let b = Dartboard()
        XCTAssertEqual(b.segment(at: b.center, holed: true), .bull)
        XCTAssertEqual(b.segment(at: b.center + Vec2(Units.meters(fromInches: 2), 0)), .bull)
        XCTAssertEqual(b.segment(at: b.center + Vec2(Units.meters(fromInches: 5), 0)), .outerBull)
        // Straight beyond the center is the 20; to the golfer's right the 6, left the 11, short the 3.
        XCTAssertEqual(b.segment(at: b.spot(20, ring: Units.meters(fromInches: 36))), .single(20))
        XCTAssertEqual(b.segment(at: b.center + Vec2(Units.meters(fromInches: 36), 0)), .single(20))
        XCTAssertEqual(b.segment(at: b.center + Vec2(0, Units.meters(fromInches: -36))), .single(6))
        XCTAssertEqual(b.segment(at: b.center + Vec2(0, Units.meters(fromInches: 36))), .single(11))
        XCTAssertEqual(b.segment(at: b.center + Vec2(Units.meters(fromInches: -36), 0)), .single(3))
        XCTAssertEqual(b.segment(at: b.spot(20, ring: Units.meters(fromInches: 72))), .treble(20))
        XCTAssertEqual(b.segment(at: b.spot(19, ring: Units.meters(fromInches: 114))), .double(19))
        XCTAssertEqual(b.segment(at: b.spot(1, ring: Units.meters(fromInches: 125))), .miss)
        // Every wedge's spot maps back to its own number.
        for n in Dartboard.numbers {
            XCTAssertEqual(b.segment(at: b.spot(n, ring: Units.meters(fromInches: 36))), .single(n))
        }
        // Bull at 20 ft, board from 10 to 30 ft.
        XCTAssertEqual(Units.feet(fromMeters: b.center.x), 20, accuracy: 1e-9)
        XCTAssertEqual(b.segment(at: Vec2(Units.meters(fromFeet: 10.1), 0)), .double(3))
        XCTAssertEqual(b.segment(at: Vec2(Units.meters(fromFeet: 9.9), 0)), .miss)
        XCTAssertEqual(Dartboard.Segment.treble(20).points, 60)
        XCTAssertEqual(Dartboard.Segment.double(16).points, 32)
    }

    func test301CountsDownWithBustAndFinish() {
        var g = DartsGame(players: 2, start: 301)
        let b = g.board
        func at(_ n: Int, _ inches: Double) -> Vec2 { b.spot(n, ring: Units.meters(fromInches: inches)) }
        // Player 0: T20 T20 T20 = 180 → 121.
        for _ in 0..<3 { g.play(restingAt: at(20, 72), holed: false) }
        XCTAssertEqual(g.scores, [121, 301])
        XCTAssertEqual(g.turn, 1)
        // Player 1: miss, 5, bull.
        g.play(restingAt: Vec2(0.5, 0), holed: false)
        g.play(restingAt: at(5, 36), holed: false)
        g.play(restingAt: b.center, holed: true)
        XCTAssertEqual(g.scores, [121, 246])
        // Player 0: T20 (61), T20 (1), then a 5 would go below zero: bust, back to 121.
        g.play(restingAt: at(20, 72), holed: false)
        XCTAssertEqual(g.scores[0], 61)
        g.play(restingAt: at(20, 72), holed: false)
        XCTAssertEqual(g.scores[0], 1)
        let t = g.play(restingAt: at(5, 36), holed: false)
        XCTAssertEqual(t?.bust, true)
        XCTAssertEqual(g.scores[0], 121)
        XCTAssertEqual(g.turn, 1)
        for _ in 0..<3 { g.play(restingAt: Vec2(0.5, 0), holed: false) }
        // Player 0 finishes 121: T20, T19 (57) → 4, D2.
        g.play(restingAt: at(20, 72), holed: false)
        g.play(restingAt: at(19, 72), holed: false)
        XCTAssertEqual(g.scores[0], 4)
        g.play(restingAt: at(2, 114), holed: false)
        XCTAssertEqual(g.winner, 0)
        XCTAssertTrue(g.isOver)
        XCTAssertNil(g.play(restingAt: b.center, holed: true))
    }

    func testDoubleOut() {
        var g = DartsGame(players: 1, start: 301, doubleOut: true)
        let b = g.board
        func at(_ n: Int, _ inches: Double) -> Vec2 { b.spot(n, ring: Units.meters(fromInches: inches)) }
        for _ in 0..<3 { g.play(restingAt: at(20, 72), holed: false) }  // 121
        g.play(restingAt: at(20, 72), holed: false)  // 61
        let one = g.play(restingAt: at(20, 72), holed: false)  // 1 can't be finished on a double: bust
        XCTAssertEqual(one?.bust, true)
        XCTAssertEqual(g.scores[0], 121)
        g.play(restingAt: at(20, 72), holed: false)  // 61
        g.play(restingAt: at(20, 36), holed: false)  // 41
        g.play(restingAt: at(1, 36), holed: false)  // 40
        XCTAssertEqual(g.scores[0], 40)
        // A single 20 then a single 20 would reach zero without a double: bust.
        g.play(restingAt: at(20, 36), holed: false)  // 20
        let t = g.play(restingAt: at(20, 36), holed: false)
        XCTAssertEqual(t?.bust, true)
        XCTAssertEqual(g.scores[0], 40)
        g.play(restingAt: at(20, 114), holed: false)  // D20
        XCTAssertEqual(g.winner, 0)
    }

    func testPlayerCountIsClamped() {
        XCTAssertEqual(DartsGame(players: 9).playerCount, 4)
        XCTAssertEqual(DartsGame(players: 0).playerCount, 1)
    }
}

final class GameRecordTests: XCTestCase {
    func testHeadToHeadAndBest() throws {
        let a = UUID(), b = UUID()
        let recs = [
            GameRecord(game: "cuppong", playerIDs: [a, b], playerNames: ["A", "B"], winner: 0, scores: [0, 3], distanceFt: 10, finished: true, detail: ""),
            GameRecord(game: "tictactoe", playerIDs: [b, a], playerNames: ["B", "A"], winner: 0, scores: [3, 2], distanceFt: 10, finished: true, detail: ""),
            GameRecord(game: "tictactoe", playerIDs: [a, b], playerNames: ["A", "B"], winner: nil, scores: [4, 4], distanceFt: 10, finished: true, detail: ""),
            GameRecord(game: "cuppong", playerIDs: [a, b], playerNames: ["A", "B"], winner: 1, scores: [2, 0], distanceFt: 10, finished: false, detail: ""),
            GameRecord(game: "circles", playerIDs: [a], playerNames: ["A"], winner: nil, scores: [31], distanceFt: 10, finished: true, detail: ""),
            GameRecord(game: "circles", playerIDs: [a], playerNames: ["A"], winner: nil, scores: [44], distanceFt: 10, finished: true, detail: ""),
        ]
        let h = GameRecord.headToHead(recs, me: a, other: b)
        XCTAssertEqual(h.wins, 1)
        XCTAssertEqual(h.losses, 1)
        XCTAssertEqual(h.draws, 1)
        XCTAssertEqual(GameRecord.bestCircles(recs, player: a)?.scores, [44])
        let data = try JSONEncoder().encode(recs[0])
        XCTAssertEqual(try JSONDecoder().decode(GameRecord.self, from: data), recs[0])
    }
}

final class AroundTheWorldTests: XCTestCase {
    func testRingsAndRestarts() {
        var g = AroundTheWorld(green: AroundTheWorld.makeGreen(seed: 3))
        XCTAssertEqual(Units.feet(fromMeters: g.distanceM), 5, accuracy: 1e-9)
        for _ in 0..<5 { XCTAssertEqual(g.record(holed: true), .next) }
        XCTAssertEqual(g.record(holed: false), .restart, "missing the sixth starts the ring over")
        XCTAssertEqual(g.ball, 0)
        XCTAssertEqual(g.ring, 0)
        for _ in 0..<5 { g.record(holed: true) }
        XCTAssertEqual(g.record(holed: true), .ringCleared(next: 1))
        XCTAssertEqual(Units.feet(fromMeters: g.distanceM), 10, accuracy: 1e-9)
        for r in 1..<4 {
            for b in 0..<6 {
                let o = g.record(holed: true)
                if b < 5 { XCTAssertEqual(o, .next) } else { XCTAssertEqual(o, r == 3 ? .finished : .ringCleared(next: r + 1)) }
            }
        }
        XCTAssertTrue(g.isFinished)
        XCTAssertEqual(g.putts, 6 + 6 + 18)
        XCTAssertEqual(g.misses, 1)
        XCTAssertEqual(g.ringPutts, [12, 6, 6, 6])
    }

    func testMissCanRestartTheWholeGame() {
        var g = AroundTheWorld(green: AroundTheWorld.makeGreen(seed: 3), startRing: 1, missRestartsGame: true)
        for _ in 0..<6 { g.record(holed: true) }
        XCTAssertEqual(g.ring, 2)
        g.record(holed: false)
        XCTAssertEqual(g.ring, 1, "back to the ring the game started on")
    }

    func testGreensAreSlopedPlayableAndBreakBothWays() {
        for seed in UInt64(1)...12 {
            let green = AroundTheWorld.makeGreen(seed: seed)
            let g = AroundTheWorld(green: green)
            XCTAssertLessThanOrEqual(green.gradient(at: g.cup).length, 0.03 + 1e-9)
            XCTAssertGreaterThan(green.gradient(at: g.cup).length, 0.005, "seed \(seed): flat at the cup")
            var leftBreaks = 0, rightBreaks = 0
            for r in 0..<AroundTheWorld.ringsFt.count {
                for b in 0..<AroundTheWorld.ballsPerRing {
                    let s = g.spot(ring: r, ball: b)
                    XCTAssertGreaterThan(green.insetDistance(s), 1.0, "seed \(seed) ring \(r) ball \(b) off the green")
                    // Which way it breaks: the slope across the line at the midpoint.
                    let u = (g.cup - s).normalized, n = Vec2(-u.y, u.x)
                    let across = green.gradient(at: (s + g.cup) / 2).dot(n)
                    if across > 0.002 { leftBreaks += 1 } else if across < -0.002 { rightBreaks += 1 }
                }
            }
            XCTAssertGreaterThan(leftBreaks, 2, "seed \(seed)")
            XCTAssertGreaterThan(rightBreaks, 2, "seed \(seed)")
            // Ball 1 is below the hole: an uphill putt.
            XCTAssertGreaterThan(green.rise(from: g.spot(ring: 0, ball: 0), to: g.cup), 0)
        }
    }
}

final class LandGrabTests: XCTestCase {
    func testGridAndNeighbors() {
        let g = LandGrab(nearFt: 10)
        for i in 0..<10 { XCTAssertEqual(g.square(at: g.center(of: i)), i) }
        // Near row, far left: 10–12 ft out, 3–5 ft left.
        XCTAssertEqual(g.square(at: Vec2(Units.meters(fromFeet: 11), Units.meters(fromFeet: 4))), 0)
        XCTAssertNil(g.square(at: Vec2(Units.meters(fromFeet: 14.1), 0)))
        XCTAssertNil(g.square(at: Vec2(Units.meters(fromFeet: 11), Units.meters(fromFeet: 5.1))))
        XCTAssertEqual(Set(LandGrab.neighbors(of: 0)), [1, 5])
        XCTAssertEqual(Set(LandGrab.neighbors(of: 7)), [2, 6, 8])
        XCTAssertEqual(Set(LandGrab.neighbors(of: 9)), [4, 8])
    }

    func testPickAndDeal() {
        var g = LandGrab()
        XCTAssertTrue(g.pick(0))
        XCTAssertFalse(g.pick(0))
        XCTAssertEqual(g.turn, 1)
        for s in 1..<10 { g.pick(s) }
        XCTAssertFalse(g.picking)
        XCTAssertEqual(g.count(0), 5)
        XCTAssertEqual(g.count(1), 5)
        XCTAssertEqual(g.turn, 0)
        var d = LandGrab()
        var rng = SplitMix64(seed: 9)
        d.deal(rng: &rng)
        XCTAssertFalse(d.picking)
        XCTAssertEqual(d.count(0), 5)
    }

    /// Picks: player 0 takes the near row, player 1 the far row.
    private func rows() -> LandGrab {
        var g = LandGrab(puttsEach: 3)
        for k in 0..<5 { g.pick(k); g.pick(k + 5) }
        return g
    }

    func testStealNeedsAnEdgeAndFlipsBoxedIn() {
        var g = rows()
        // Player 0 steals 5 (above his 0): touching, so it's his. Square 5's far-row neighbor 6 isn't boxed in.
        XCTAssertEqual(g.play(restingAt: g.center(of: 5)), .stole(square: 5, flipped: []))
        // Player 1 can't take 5 straight back (locked), and lands there.
        XCTAssertEqual(g.play(restingAt: g.center(of: 5)), .locked(square: 5))
        // Player 0 steals 7; then 6 has neighbors 1, 5, 7: all his, so it flips.
        XCTAssertEqual(g.play(restingAt: g.center(of: 7)), .stole(square: 7, flipped: [6]))
        XCTAssertEqual(g.count(0), 8)
        // Player 1 putts into his own square 9, then 0 misses.
        XCTAssertEqual(g.play(restingAt: g.center(of: 9)), .own(square: 9))
        XCTAssertEqual(g.play(restingAt: Vec2(1, 0)), .missed)
        XCTAssertEqual(g.putts, [3, 2])
        XCTAssertFalse(g.isOver)
        // Player 1 steals 3 (under his 8) for the last putt; 4 (neighbors 3 and 9) is boxed in
        // and flips too. 3 putts each, 6 to 4.
        XCTAssertEqual(g.play(restingAt: g.center(of: 3)), .stole(square: 3, flipped: [4]))
        XCTAssertEqual(g.count(0), 6)
        XCTAssertTrue(g.isOver)
        XCTAssertEqual(g.winner, 0)
    }

    func testNotTouchingAndTargets() {
        var g = LandGrab()
        // Player 0: 0,1,2,3,4 (near row) except swap: give player 0 the left column and corners.
        for s in [0, 9, 5, 8, 1, 7, 6, 3, 2, 4] { g.pick(s) }
        // Player 0 owns 0,5,1,6,2; player 1 owns 9,8,7,3,4.
        XCTAssertEqual(Set(g.targets), [7, 3])
        XCTAssertEqual(g.play(restingAt: g.center(of: 9)), .notTouching(square: 9))
    }

    func testTakingEverythingWins() {
        var g = LandGrab()
        for s in [0, 1, 5, 6, 2, 3, 7, 8, 4, 9] { g.pick(s) }
        // 0: 0,5,2,7,4  1: 1,6,3,8,9. Player 0 steals 1 → 6 boxed (1,5,7 his) flips? 6's neighbors 1,5,7: yes.
        XCTAssertEqual(g.play(restingAt: g.center(of: 1)), .stole(square: 1, flipped: [6]))
        g.play(restingAt: Vec2(1, 0))  // player 1 misses
        // Steal 3: then 8 (3,7,9) not boxed (9 is his); steal 9 later.
        XCTAssertEqual(g.play(restingAt: g.center(of: 3)), .stole(square: 3, flipped: []))
        g.play(restingAt: Vec2(1, 0))
        // Steal 9: 8's neighbors 3,7,9 all his → flips, and that's all ten.
        XCTAssertEqual(g.play(restingAt: g.center(of: 9)), .stole(square: 9, flipped: [8]))
        XCTAssertEqual(g.winner, 0)
        XCTAssertTrue(g.isOver)
    }
}
