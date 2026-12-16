import XCTest
@testable import PuttCore

final class ClimbLadderTests: XCTestCase {
    private func shot(_ v: Double) -> ShotMeasurement {
        ShotMeasurement(speedMps: v * 1.3, directionRad: 0, impactTimeSec: 0, decelMps2: 0.25, pointCount: 40, spanSec: 0.8,
                        lineRmsM: 0.001, alongRmsM: 0.0005, rollEquivalentSpeedMps: v)
    }

    func testZone() {
        XCTAssertEqual(DistanceDrill.climbZoneM(forDistanceM: Units.meters(fromFeet: 3)), Units.meters(fromFeet: 1), accuracy: 1e-12)
        XCTAssertEqual(DistanceDrill.climbZoneM(forDistanceM: Units.meters(fromFeet: 30)), Units.meters(fromFeet: 3), accuracy: 1e-12)
    }

    func testEarnsRungsAndScores() {
        var d = DistanceDrill(mode: .climb(distancesM: [Units.meters(fromFeet: 3), Units.meters(fromFeet: 6)]), stimpFt: 10)
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        func v(_ ft: Double) -> Double { (2 * aR * Units.meters(fromFeet: ft)).squareRoot() }
        d.play(shot(v(1.5)))                 // 1.5 ft short of 3: miss, repeat
        XCTAssertEqual(d.climbRung?.index, 0)
        d.play(shot(v(3.6)))                 // through the hole at a dying pace: holed
        XCTAssertEqual(d.climbRung?.index, 1)
        XCTAssertEqual(Units.feet(fromMeters: d.currentTargetM), 6, accuracy: 1e-9)
        d.play(shot(v(5.3)))                 // 0.7 ft short of 6: inside 1 ft, top rung cleared
        XCTAssertEqual(d.lastClimbScore, 3)
        XCTAssertEqual(d.climbRung?.index, 0)
        XCTAssertEqual(d.climbPutts, 0)
    }
}

final class RoundTests: XCTestCase {
    func testCourseIsRepeatableAndPlayable() {
        let a = Course.generated(seed: 11, holes: 4), b = Course.generated(seed: 11, holes: 4)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.holes.count, 4)
        for h in a.holes {
            let g = a.green(for: h)
            let d = (g.cups[h.cupIndex] - h.start).length
            XCTAssertTrue((Units.meters(fromFeet: 8)...Units.meters(fromFeet: 70)).contains(d))
        }
    }

    /// Speed and line that hole out from `from` on `g`, found by search (the "perfect read").
    private func perfectPutt(_ r: Round) -> (v: Double, line: Double) {
        let sim = RollSimulator(sampleIntervalSec: 0.05)
        var best = (v: 1.0, line: 0.0, d: Double.infinity)
        let base = r.aimRad
        for li in -40...40 {
            let line = Double(li) * 0.0025
            var lo = 0.2, hi = 6.0
            for _ in 0..<30 {
                let mid = (lo + hi) / 2
                let res = sim.simulate(on: r.green, from: r.ball, launchSpeedMps: mid, directionRad: base + line)
                // Distance travelled toward the cup's line past the cup?
                let toCup = r.cup - r.ball
                if (res.finalPosition - r.ball).dot(toCup.normalized) < toCup.length + 0.25 { lo = mid } else { hi = mid }
            }
            let v = (lo + hi) / 2
            let res = sim.simulate(on: r.green, from: r.ball, launchSpeedMps: v, directionRad: base + line, cup: r.cup)
            if res.outcome == .holed { return (v, line) }
            let miss = res.samples.map { ($0.position - r.cup).length }.min() ?? .infinity
            if miss < best.d { best = (v, line, miss) }
        }
        return (best.v, best.line)
    }

    func testHoleOutAndScorecard() {
        var r = Round(course: Course.generated(seed: 5, holes: 2))
        let p = perfectPutt(r)
        let putt = r.play(rollOutSpeedMps: p.v, launchSpeedMps: p.v * 1.3, startLineRad: p.line)!
        XCTAssertTrue(putt.holed, "the searched read should drop")
        XCTAssertTrue(r.holeDone)
        XCTAssertEqual(r.scorecard.map(\.strokes), [1])
        XCTAssertEqual(r.toPar, -1)
        r.nextHole()
        XCTAssertEqual(r.holeIndex, 1)
        XCTAssertFalse(r.holeDone)
        XCTAssertEqual(r.aimPoint, r.cup)
    }

    func testNextPuttFromWhereItStopped() {
        var r = Round(course: Course.generated(seed: 6, holes: 1))
        let start = r.ball
        let putt = r.play(rollOutSpeedMps: 0.6, launchSpeedMps: 0.8, startLineRad: 0)!
        XCTAssertFalse(putt.holed)
        XCTAssertEqual(r.ball, putt.roll.finalPosition)
        XCTAssertNotEqual(r.ball, start)
        XCTAssertEqual(r.strokes, [1])
        XCTAssertEqual(r.aimPoint, r.cup)
    }

    func testOutOfBoundsIsReplacedWithPenalty() {
        var r = Round(course: Course.generated(seed: 8, holes: 1))
        // Aim directly away from the cup, very hard: off the green and far beyond.
        r.aimPoint = r.ball + (r.ball - r.cup)
        let start = r.ball
        let putt = r.play(rollOutSpeedMps: 6, launchSpeedMps: 8, startLineRad: 0)!
        XCTAssertTrue(putt.outOfBounds)
        XCTAssertEqual(r.ball, start, "replayed from where it was hit")
        XCTAssertEqual(putt.nextLie, start)
        XCTAssertEqual(r.strokes, [2])
    }

    func testRestingInTheFringeIsNoPenalty() {
        // A putt that stops just off the green, inside the fringe, is played from there.
        let r0 = Round(course: Course.generated(seed: 8, holes: 1))
        var found = false
        for v in stride(from: 0.4, through: 4.0, by: 0.02) {
            var r = r0
            r.aimPoint = r.ball + (r.ball - r.cup)
            let start = r.ball
            let putt = r.play(rollOutSpeedMps: v, launchSpeedMps: v, startLineRad: 0)!
            let off = r.green.contains(putt.roll.finalPosition) ? 0 : r.green.nearestEdgePoint(to: putt.roll.finalPosition).distanceM
            if off > 0.05 && off < Round.outOfBoundsM - 0.05 {
                XCTAssertFalse(putt.outOfBounds)
                XCTAssertNotEqual(r.ball, start)
                XCTAssertEqual(r.strokes, [1])
                found = true
                break
            }
            if off > Round.outOfBoundsM { XCTAssertTrue(putt.outOfBounds); XCTAssertEqual(r.ball, start) }
        }
        XCTAssertTrue(found, "some speed should stop in the fringe")
    }

    func testPickUpAtMaxStrokes() {
        var r = Round(course: Course.generated(seed: 9, holes: 1))
        r.maxStrokes = 3
        for _ in 0..<3 { r.play(rollOutSpeedMps: 0.05, launchSpeedMps: 0.07, startLineRad: 0) }
        XCTAssertTrue(r.holeDone)
        XCTAssertEqual(r.scorecard.first?.strokes, 3)
        XCTAssertNil(r.play(rollOutSpeedMps: 1, launchSpeedMps: 1, startLineRad: 0))
    }

    func testAimOffset() {
        var r = Round(course: Course.generated(seed: 10, holes: 1))
        r.moveAim(leftByM: 0.108)
        XCTAssertEqual(r.aimOffsetM, 0.108, accuracy: 1e-9)
        r.resetAim()
        XCTAssertEqual(r.aimOffsetM, 0, accuracy: 1e-12)
    }
}

final class FeelDistanceTests: XCTestCase {
    func testRuleMatchesTheSimulatorOnSlopes() {
        // Straight uphill / downhill planes: the putt that rolls `path` needs the flat speed of the feel distance.
        for slope in [-0.02, 0.0, 0.015, 0.03] {
            let grid = HeightGrid(min: Vec2(-20, -5), max: Vec2(20, 5), cellSizeM: 0.5) { slope * $0.x }
            let g = Green(name: "", stimpFt: 11, outline: [Vec2(-19, -4), Vec2(19, -4), Vec2(19, 4), Vec2(-19, 4)], heights: grid, cups: [])
            let path = 5.0
            let feel = FeelDistance.playsLikeM(pathM: path, riseM: slope * path, stimpFt: 11)
            let v = FlatRoll(stimpFt: 11).launchSpeedMps(forDistanceM: feel)
            let r = RollSimulator().simulate(on: g, from: .zero, launchSpeedMps: v, directionRad: 0)
            XCTAssertEqual(r.finalPosition.x, path, accuracy: 0.01, "slope \(slope)")
        }
        // SPEC: per inch of rise about 1.28 × stimp inches.
        let perInch = FeelDistance.playsLikeM(pathM: 0, riseM: Units.meters(fromInches: 1), stimpFt: 10)
        XCTAssertEqual(Units.inches(fromMeters: perInch), 12.8, accuracy: 0.1)
    }

    func testCSV() {
        let rec = PuttRecord(time: Date(timeIntervalSince1970: 0), mode: "drill", stimpFt: 10, distanceToHoleM: 3.048,
                             launchSpeedMps: 2, rollOutSpeedMps: 1.5, startLineRad: 0.01, holed: false, rolledM: 2.9,
                             longM: -0.148, leftM: 0.02, leaveM: 0.15)
        let csv = PuttRecord.csv([rec])
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[1].split(separator: ",", omittingEmptySubsequences: false).count,
                       PuttRecord.csvHeader.split(separator: ",").count)
        XCTAssertTrue(lines[1].hasPrefix("1970-01-01T00:00:00Z,drill,,10.0,10.00,"))
    }
}

final class ParGimmeStrokesGainedTests: XCTestCase {
    func testParThreeFromFiftyFeet() {
        XCTAssertEqual(Course.par(forFirstPuttM: Units.meters(fromFeet: 49.9)), 2)
        XCTAssertEqual(Course.par(forFirstPuttM: Units.meters(fromFeet: 50)), 3)
        let c = Course.generated(seed: 21, holes: 18)
        for h in c.holes {
            let g = c.green(for: h)
            XCTAssertEqual(h.par, Course.par(forFirstPuttM: (h.start - g.cups[h.cupIndex]).length))
        }
        XCTAssertTrue(c.holes.contains { $0.par == 3 }, "8–70 ft band should give some long lags")
    }

    func testBaselineInterpolates() {
        let b = PuttingBaseline.pgaTour
        XCTAssertEqual(b.expectedPutts(fromM: Units.meters(fromFeet: 20)), 1.87, accuracy: 1e-9)
        XCTAssertEqual(b.expectedPutts(fromM: Units.meters(fromFeet: 25)), 1.925, accuracy: 1e-9)
        XCTAssertEqual(b.expectedPutts(fromM: 0.05), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(b.expectedPutts(fromM: Units.meters(fromFeet: 120)), 2.4)
        var prev = 0.0
        for ft in stride(from: 1.0, through: 120, by: 0.5) {
            let e = b.expectedPutts(fromM: Units.meters(fromFeet: ft))
            XCTAssertGreaterThanOrEqual(e, prev)
            prev = e
        }
    }

    private func putt(fromFt: Double, leaveFt: Double, holed: Bool = false, gimme: Bool = false) -> GreenPutt {
        let cup = Vec2(0, 0)
        let rest = Vec2(Units.meters(fromFeet: leaveFt), 0)
        let roll = RollResult(outcome: holed ? .holed : .stopped, finalPosition: holed ? cup : rest, durationSec: 1,
                              pathLengthM: 1, samples: [])
        return GreenPutt(from: Vec2(-Units.meters(fromFeet: fromFt), 0), cup: cup, aimRad: 0, startLineRad: 0,
                         rollOutSpeedMps: 1, launchSpeedMps: 1, roll: roll, outOfBounds: false,
                         nextLie: holed ? cup : rest, gimme: gimme)
    }

    func testStrokesGainedPerPutt() {
        let b = PuttingBaseline.pgaTour
        // Made 20-footer: 1.87 − 0 − 1.
        XCTAssertEqual(RoundSummary.strokesGained(putt(fromFt: 20, leaveFt: 0, holed: true), baseline: b), 0.87, accuracy: 1e-9)
        // Lag from 20 ft to 3 ft: 1.87 − 1.04 − 1.
        XCTAssertEqual(RoundSummary.strokesGained(putt(fromFt: 20, leaveFt: 3), baseline: b), -0.17, accuracy: 1e-9)
        // Lag into a gimme: the tap-in is one stroke.
        XCTAssertEqual(RoundSummary.strokesGained(putt(fromFt: 20, leaveFt: 2, gimme: true), baseline: b), -0.13, accuracy: 1e-9)
    }

    func testGimmeFinishesTheHole() {
        var r = Round(course: Course.generated(seed: 6, holes: 2))
        r.gimmeM = 100  // anything that stops on the green is a gimme
        let p = r.play(rollOutSpeedMps: 0.6, launchSpeedMps: 0.8, startLineRad: 0)!
        XCTAssertFalse(p.holed)
        XCTAssertTrue(p.gimme)
        XCTAssertTrue(r.holeDone)
        XCTAssertEqual(r.strokes, [2])
        XCTAssertEqual(r.ball, r.cup)
    }

    func testNoGimmeWhenOff() {
        var r = Round(course: Course.generated(seed: 6, holes: 1))
        let p = r.play(rollOutSpeedMps: 0.6, launchSpeedMps: 0.8, startLineRad: 0)!
        XCTAssertFalse(p.gimme)
        XCTAssertFalse(r.holeDone)
    }

    func testRoundSummaryAddsUp() {
        var r = Round(course: Course.generated(seed: 33, holes: 3))
        r.gimmeM = Units.meters(fromFeet: 3)
        for _ in 0..<3 {
            while !r.holeDone {
                // Putt straight at the hole at a speed that rolls about the distance.
                let d = r.distanceToCupM
                let v = FlatRoll(stimpFt: r.green.stimpFt).launchSpeedMps(forDistanceM: d * 0.9)
                r.play(rollOutSpeedMps: v, launchSpeedMps: v, startLineRad: 0)
            }
            if r.holeIndex < 2 { r.nextHole() }
        }
        let s = RoundSummary(round: r)
        XCTAssertEqual(s.holes, 3)
        XCTAssertEqual(s.strokes, r.strokes.reduce(0, +))
        XCTAssertEqual(s.bands.reduce(0) { $0 + $1.attempts }, r.putts.count)
        // Per-putt strokes gained sums to the per-hole total (no penalties or pick-ups here).
        if !r.putts.contains(where: \.outOfBounds), r.strokes.allSatisfy({ $0 < r.maxStrokes }) {
            XCTAssertEqual(s.bands.reduce(0) { $0 + $1.strokesGained }, s.strokesGained, accuracy: 1e-9)
        }
        XCTAssertNotNil(s.firstPuttLeaveM)
        let made = r.putts.filter(\.holed)
        XCTAssertEqual(s.puttsMade, made.count)
        XCTAssertEqual(s.bands.reduce(0) { $0 + $1.makes }, s.puttsMade)
        let total = made.reduce(0.0) { $0 + ($1.from - $1.cup).length }
        XCTAssertEqual(s.madeDistanceM, total, accuracy: 1e-9)
        if made.isEmpty { XCTAssertNil(s.longestMadeM) }
        else {
            XCTAssertEqual(s.longestMadeM!, made.map { ($0.from - $0.cup).length }.max()!, accuracy: 1e-9)
            XCTAssertLessThanOrEqual(s.longestMadeM!, s.madeDistanceM + 1e-9)
        }
    }

    func testMadeStatsCountOnlyHoledPutts() {
        // One hole holed from the start in one stroke: made distance is the start distance.
        var r = Round(course: Course.generated(seed: 34, holes: 1))
        let d = r.distanceToCupM
        var tries = 0
        while !r.holeDone && tries < 12 {
            let v = FlatRoll(stimpFt: r.green.stimpFt).launchSpeedMps(forDistanceM: r.distanceToCupM + 0.3)
            r.play(rollOutSpeedMps: v, launchSpeedMps: v, startLineRad: 0)
            tries += 1
        }
        let s = RoundSummary(round: r)
        let made = r.putts.filter(\.holed)
        XCTAssertEqual(s.puttsMade, made.count)
        XCTAssertLessThanOrEqual(s.puttsMade, 1)
        if r.putts.count == 1 && r.putts[0].holed {
            XCTAssertEqual(s.madeDistanceM, d, accuracy: 1e-6)
            XCTAssertEqual(s.longestMadeM!, d, accuracy: 1e-6)
        }
    }
}

final class SavedCourseTests: XCTestCase {
    func testSavedCourseRoundTripsAndPlaysTheSame() throws {
        let c = Course.generated(seed: 44, holes: 2)
        let saved = c.savingGreens()
        XCTAssertNotNil(saved.holes[0].green)
        let back = try Course.decoded(try saved.encoded())
        XCTAssertEqual(back.holes.count, 2)
        for (a, b) in zip(c.holes, back.holes) {
            XCTAssertEqual(c.green(for: a).heights, back.green(for: b).heights)
            XCTAssertEqual(c.green(for: a).outline, back.green(for: b).outline)
        }
        var r1 = Round(course: c), r2 = Round(course: back)
        let p1 = r1.play(rollOutSpeedMps: 1.2, launchSpeedMps: 1.5, startLineRad: 0.01)!
        let p2 = r2.play(rollOutSpeedMps: 1.2, launchSpeedMps: 1.5, startLineRad: 0.01)!
        XCTAssertEqual(p1.roll.finalPosition.x, p2.roll.finalPosition.x, accuracy: 1e-6)
        XCTAssertEqual(p1.roll.finalPosition.y, p2.roll.finalPosition.y, accuracy: 1e-6)
    }

    func testCourseStimpAppliesToSavedGreens() {
        var c = Course.generated(seed: 45, holes: 1).savingGreens()
        c.stimpFt = 12
        XCTAssertEqual(c.green(for: c.holes[0]).stimpFt, 12)
    }
}

final class RoundSummaryCodingTests: XCTestCase {
    func testSummaryEncodes() throws {
        var r = Round(course: Course.generated(seed: 6, holes: 1))
        r.gimmeM = 100
        r.play(rollOutSpeedMps: 0.6, launchSpeedMps: 0.8, startLineRad: 0)
        let data = try JSONEncoder().encode(RoundSummary(round: r))
        XCTAssertGreaterThan(data.count, 50)
    }
}
