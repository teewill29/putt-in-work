import XCTest
@testable import PuttCore

final class CupCaptureTests: XCTestCase {
    private let sim = RollSimulator()
    private let green = FlatSurface(stimpFt: 10)

    /// A ball reaching the cup's edge at `speed`, `offset` off the center line.
    private func roll(atEdge speed: Double, offset: Double = 0) -> RollResult {
        let start = Vec2(-0.2, offset)
        let aR = green.rollingResistanceMps2
        // Speed at x = −edge must be `speed`: v0² = speed² + 2·a·(0.2 − edge chord half-length).
        let half = (max(0, Cup.radiusM * Cup.radiusM - offset * offset)).squareRoot()
        let v0 = (speed * speed + 2 * aR * (0.2 - half)).squareRoot()
        return sim.simulate(on: green, from: start, launchSpeedMps: v0, directionRad: 0, cup: .zero)
    }

    func testCenterPuttAt1_5Drops() {
        XCTAssertEqual(roll(atEdge: 1.5).outcome, .holed)
    }

    func testCenterPuttAt1_8LipsOut() {
        let r = roll(atEdge: 1.8)
        XCTAssertEqual(r.outcome, .stopped)
        XCTAssertGreaterThan(r.finalPosition.x, 1.0)
    }

    func testDyingPuttDrops() {
        XCTAssertEqual(roll(atEdge: 0.05).outcome, .holed)
        XCTAssertEqual(roll(atEdge: 0.3, offset: 0.04).outcome, .holed)
    }

    func testCenterMissingTheCupNeverDrops() {
        let r = sim.simulate(on: green, from: Vec2(-0.5, Cup.radiusM + 0.001), launchSpeedMps: 1.0, directionRad: 0, cup: .zero)
        XCTAssertEqual(r.outcome, .stopped)
    }

    func testEdgeHitDropsOnlySlowly() {
        // 1 cm inside the edge the chord is short: firm putts lip out, slow ones drop.
        XCTAssertEqual(roll(atEdge: 1.2, offset: Cup.radiusM - 0.01).outcome, .stopped)
        XCTAssertEqual(roll(atEdge: 0.3, offset: Cup.radiusM - 0.01).outcome, .holed)
    }
}

final class DistanceDrillTests: XCTestCase {
    private func shot(rollOut v: Double, leftRad: Double = 0) -> ShotMeasurement {
        ShotMeasurement(speedMps: v * 1.3, directionRad: leftRad, impactTimeSec: 0, decelMps2: 0.25, pointCount: 40,
                        spanSec: 0.8, lineRmsM: 0.001, alongRmsM: 0.0005, rollEquivalentSpeedMps: v)
    }

    func testShortPuttStopsWhereTheGreenSays() {
        var drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: 10)), stimpFt: 10)
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        let want = Units.meters(fromFeet: 8)
        let p = drill.play(shot(rollOut: (2 * aR * want).squareRoot()))
        XCTAssertFalse(p.holed)
        XCTAssertEqual(p.rolledM, want, accuracy: 0.002)
        XCTAssertEqual(p.longM, -Units.meters(fromFeet: 2), accuracy: 0.002)
        XCTAssertEqual(p.leaveM, Units.meters(fromFeet: 2), accuracy: 0.002)
        XCTAssertEqual(p.launchSpeedMps, p.rollOutSpeedMps * 1.3, accuracy: 1e-12)
    }

    func testStimpChangesTheRoll() {
        // The same putt rolls stimp-proportionally farther on a faster green.
        let m = shot(rollOut: 1.5)
        var slow = DistanceDrill(stimpFt: 8), fast = DistanceDrill(stimpFt: 12)
        XCTAssertEqual(fast.play(m).rolledM / slow.play(m).rolledM, 12.0 / 8.0, accuracy: 0.005)
    }

    func testStraightPuttWithGoodSpeedIsHoled() {
        var drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: 10)), stimpFt: 10)
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        // Would stop 1.5 ft past the hole.
        let p = drill.play(shot(rollOut: (2 * aR * Units.meters(fromFeet: 11.5)).squareRoot()))
        XCTAssertTrue(p.holed)
        XCTAssertEqual(p.leaveM, 0)
        XCTAssertEqual(p.longM, 0)
    }

    func testStartLineMissesWide() {
        var drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: 10)), stimpFt: 10)
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        let v = (2 * aR * Units.meters(fromFeet: 11)).squareRoot()
        let p = drill.play(shot(rollOut: v, leftRad: Units.radians(fromDegrees: 2)))
        XCTAssertFalse(p.holed)
        // 2° left over 11 ft ≈ 4.6 in left.
        XCTAssertEqual(Units.inches(fromMeters: p.leftM), 132 * sin(Units.radians(fromDegrees: 2)), accuracy: 0.1)
        XCTAssertEqual(p.rolledM, Units.meters(fromFeet: 11), accuracy: 0.002)
    }

    func testLadderClimbsAndWraps() {
        var drill = DistanceDrill(mode: .ladder(distancesM: [1, 2, 3]))
        XCTAssertEqual(drill.currentTargetM, 1)
        drill.play(shot(rollOut: 0.5))
        XCTAssertEqual(drill.currentTargetM, 2)
        drill.advance()
        XCTAssertEqual(drill.currentTargetM, 3)
        drill.advance()
        XCTAssertEqual(drill.currentTargetM, 1)
        XCTAssertEqual(drill.putts.first?.targetM, 1)
    }

    func testRandomTargetsAreWholeFeetInRangeAndRepeatable() {
        let mode = DrillTargetMode.random(minM: Units.meters(fromFeet: 5), maxM: Units.meters(fromFeet: 20))
        var a = DistanceDrill(mode: mode, seed: 7), b = DistanceDrill(mode: mode, seed: 7)
        var seen = Set<Int>()
        var last = -1.0
        for _ in 0..<60 {
            let ft = Units.feet(fromMeters: a.currentTargetM)
            XCTAssertEqual(ft, ft.rounded(), accuracy: 1e-9)
            XCTAssertTrue((5...20).contains(Int(ft.rounded())))
            XCTAssertNotEqual(a.currentTargetM, last)
            XCTAssertEqual(a.currentTargetM, b.currentTargetM)
            seen.insert(Int(ft.rounded()))
            last = a.currentTargetM
            a.advance(); b.advance()
        }
        XCTAssertGreaterThan(seen.count, 10)
    }

    func testFixedNudgeAndModeChangeReset() {
        var drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: 10)))
        drill.nudgeFixedTarget(byM: Units.meters(fromFeet: 1))
        XCTAssertEqual(Units.feet(fromMeters: drill.currentTargetM), 11, accuracy: 1e-9)
        drill.nudgeFixedTarget(byM: -100)
        XCTAssertEqual(Units.feet(fromMeters: drill.currentTargetM), 1, accuracy: 1e-9)
        drill.mode = .standardLadder
        XCTAssertEqual(Units.feet(fromMeters: drill.currentTargetM), 3, accuracy: 1e-9)
    }

    func testStats() {
        var drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: 20)), stimpFt: 10)
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        func v(_ ft: Double) -> Double { (2 * aR * Units.meters(fromFeet: ft)).squareRoot() }
        let wide = Units.radians(fromDegrees: 3)
        drill.play(shot(rollOut: v(18)))                  // 2 ft short
        drill.play(shot(rollOut: v(24), leftRad: wide))   // 4 ft long, 3° left: misses (12.6 in wide at the hole)
        drill.play(shot(rollOut: v(21)))                  // 1 ft past, straight: holed
        let s = try! XCTUnwrap(drill.stats)
        let long2 = 24 * cos(wide) - 20, left2 = 24 * sin(wide)
        let leave2 = (long2 * long2 + left2 * left2).squareRoot()
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.holed, 1)
        XCTAssertEqual(s.insideThreeFeet, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(Units.feet(fromMeters: s.averageLeaveM), (2 + leave2) / 3, accuracy: 0.01)
        XCTAssertEqual(Units.feet(fromMeters: s.meanLongM), (-2 + long2) / 3, accuracy: 0.01)
        let longs = [-2, long2, 0], m = longs.reduce(0, +) / 3
        XCTAssertEqual(Units.feet(fromMeters: s.longSpreadM), (longs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / 2).squareRoot(), accuracy: 0.01)
        XCTAssertEqual(s.startLineSpreadRad, wide / 3.0.squareRoot(), accuracy: 1e-9)
    }
}
