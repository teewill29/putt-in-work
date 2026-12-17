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

    // MARK: Lip-outs (owner, Dec 17 2026: a firm putt over the edge rolled straight on)

    /// Direction of travel after the ball leaves the cup.
    private func exitHeadingDeg(_ r: RollResult) -> Double? {
        guard let i = r.samples.firstIndex(where: { $0.position.x > 0 && $0.position.length > Cup.radiusM + 5e-5 }) else { return nil }
        let v = r.samples[i].velocity
        return atan2(v.y, v.x) * 180 / .pi
    }

    func testLipOutTurnsAroundTheCupAndSlows() throws {
        // Catching the right side of the cup (y < 0) with pace: it spins out to the left, round the cup.
        let r = roll(atEdge: 1.2, offset: -0.04)
        XCTAssertEqual(r.outcome, .stopped)
        let heading = try XCTUnwrap(exitHeadingDeg(r))
        print(String(format: "lip-out at 1.2 m/s, 4 cm off center: leaves heading %.1f°", heading))
        XCTAssertGreaterThan(heading, 5)
        XCTAssertLessThan(heading, 120)
        // Mirror image on the left side.
        let l = roll(atEdge: 1.2, offset: 0.04)
        XCTAssertEqual(try XCTUnwrap(exitHeadingDeg(l)), -heading, accuracy: 0.5)
        // Slower than it came in.
        let exit = r.samples.first { $0.position.x > 0 && $0.position.length > Cup.radiusM + 5e-5 }!
        XCTAssertLessThan(exit.velocity.length, 1.2)
        // It stops well short of where the straight-through ball (no cup) would.
        let free = sim.simulate(on: green, from: Vec2(-0.2, -0.04), launchSpeedMps: r.samples[0].velocity.length, directionRad: 0)
        XCTAssertLessThan(r.finalPosition.x, free.finalPosition.x - 0.2)
    }

    func testCenterLipOutCarriesStraightOnSlower() throws {
        let r = roll(atEdge: 2.0)
        XCTAssertEqual(r.outcome, .stopped)
        XCTAssertEqual(try XCTUnwrap(exitHeadingDeg(r)), 0, accuracy: 0.1)
        let exit = r.samples.first { $0.position.x > 0 && $0.position.length > Cup.radiusM + 5e-5 }!
        XCTAssertLessThan(exit.velocity.length, 1.5)
        XCTAssertGreaterThan(exit.velocity.length, 1.0)
    }

    /// The speed a putt can carry and still drop falls the further off center it catches the cup.
    func testCaptureSpeedFallsOffCenter() {
        func fastestHoled(offset: Double) -> Double {
            var lo = 0.02, hi = 2.5
            for _ in 0..<30 {
                let mid = (lo + hi) / 2
                if roll(atEdge: mid, offset: offset).outcome == .holed { lo = mid } else { hi = mid }
            }
            return lo
        }
        let center = fastestHoled(offset: 0), two = fastestHoled(offset: 0.02), four = fastestHoled(offset: 0.04)
        let edge = fastestHoled(offset: 0.05)
        print(String(format: "capture speed: center %.2f, 2 cm off %.2f, 4 cm off %.2f, 5 cm off %.2f m/s", center, two, four, edge))
        XCTAssertEqual(center, 1.64, accuracy: 0.05)  // PHYSICS.md: 0.108 m / 0.066 s
        XCTAssertLessThan(two, center)
        XCTAssertLessThan(four, two)
        XCTAssertLessThan(edge, four)
        XCTAssertGreaterThan(edge, 0.05)
    }

    func testLipOutCanDropInTheNextCup() throws {
        // Cup pong: a lip-out off one cup rolls on and drops in the cup its new line reaches.
        let lip = roll(atEdge: 0.9, offset: -0.04)
        XCTAssertEqual(lip.outcome, .stopped)
        let after = try XCTUnwrap(lip.samples.first { $0.position.x > 0 && $0.position.length > Cup.radiusM + 5e-5 })
        let next = after.position + after.velocity.normalized * 0.2
        let start = Vec2(-0.2, -0.04)
        let r = sim.simulate(on: green, from: start, initialVelocity: lip.samples[0].velocity, cups: [.zero, next])
        XCTAssertEqual(r.outcome, .holed)
        XCTAssertEqual(r.cupIndex, 1)
    }

    func testRimExitRules() throws {
        let n = Vec2(1, 0)
        // Not enough outward speed to climb the depth it fell: falls back in.
        XCTAssertNil(RollSimulator.rimExit(velocity: Vec2(0.1, 0.5), outward: n, dropM: 0.005))
        // Moving away from the rim already (can't happen at the far rim): treated as in.
        XCTAssertNil(RollSimulator.rimExit(velocity: Vec2(-0.5, 0.5), outward: n, dropM: 0))
        let out = try XCTUnwrap(RollSimulator.rimExit(velocity: Vec2(1, 0.5), outward: n, dropM: 0.005))
        XCTAssertEqual(out.y, 0.5 * RollSimulator.rimAlongKeep, accuracy: 1e-12)
        XCTAssertEqual(out.x, (1 - 10.0 / 7.0 * 9.81 * 0.005).squareRoot() * RollSimulator.rimOutwardKeep, accuracy: 1e-12)
        // A ball 1 cm inside the rim can sink only 2.5 mm, however long it hangs there.
        XCTAssertEqual(RollSimulator.dropDepthM(overHoleSec: 1, maxInsideM: 0.01), 0.00249, accuracy: 1e-5)
        XCTAssertEqual(RollSimulator.dropDepthM(overHoleSec: 0.02, maxInsideM: 0.05), 0.5 * 9.81 * 0.0004, accuracy: 1e-12)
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
