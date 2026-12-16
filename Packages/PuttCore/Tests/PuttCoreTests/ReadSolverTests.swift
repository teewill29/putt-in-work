import XCTest
@testable import PuttCore

/// A tilted plane: height = gradient · p.
private struct Plane: Surface {
    var stimpFt: Double
    var grad: Vec2
    func rollingResistanceMps2(at p: Vec2) -> Double { GreenSpeed.rollingResistanceMps2(stimpFt: stimpFt) }
    func gradient(at p: Vec2) -> Vec2 { grad }
}

final class ReadSolverTests: XCTestCase {
    let past = Units.meters(fromFeet: 1)
    let fine = RollSimulator(timeStepSec: 0.001, sampleIntervalSec: 1.0 / 120.0)

    func testFlatPuttIsStraightAndFeelsItsLengthPlusFinish() throws {
        let s = FlatSurface(stimpFt: 10)
        let ball = Vec2(0, 0), cup = Vec2(4, 1)
        let r = try XCTUnwrap(ReadSolver.solve(on: s, ball: ball, cup: cup, pastM: past))
        XCTAssertEqual(r.startLineRad, 0, accuracy: 1e-4)
        XCTAssertEqual(r.aimOffsetM, 0, accuracy: 0.001)
        XCTAssertEqual(r.feelM, (cup - ball).length + past, accuracy: 0.01)
    }

    func testStraightUphillMatchesTheEnergyRule() throws {
        for stimp in [8.0, 10, 12] {
            let slope = 0.02
            let s = Plane(stimpFt: stimp, grad: Vec2(slope, 0))  // uphill toward +x
            let d = 5.0
            let r = try XCTUnwrap(ReadSolver.solve(on: s, ball: .zero, cup: Vec2(d, 0), pastM: past, riseM: slope * d))
            XCTAssertEqual(r.startLineRad, 0, accuracy: 1e-3)
            // Energy: feel = path + (5/7)·g·rise / a_r over the whole roll (to the finish past the hole).
            let total = d + past
            let expected = FeelDistance.playsLikeM(pathM: total, riseM: slope * total, stimpFt: stimp)
            XCTAssertEqual(r.feelM, expected, accuracy: 0.02, "stimp \(stimp)")
            XCTAssertGreaterThan(r.feelM, total + 0.5)
        }
    }

    func testDownhillFeelsShorter() throws {
        let s = Plane(stimpFt: 10, grad: Vec2(-0.015, 0))
        let r = try XCTUnwrap(ReadSolver.solve(on: s, ball: .zero, cup: Vec2(4, 0), pastM: past))
        let expected = FeelDistance.playsLikeM(pathM: 4 + past, riseM: -0.015 * (4 + past), stimpFt: 10)
        XCTAssertEqual(r.feelM, expected, accuracy: 0.02)
        XCTAssertLessThan(r.feelM, 4)
    }

    func testSideSlopeAimsHighAndTheReadHoles() throws {
        // Ground rises to the left (+y): the ball breaks right, so the read aims left.
        let s = Plane(stimpFt: 10, grad: Vec2(0, 0.02))
        let ball = Vec2.zero, cup = Vec2(4, 0)
        let r = try XCTUnwrap(ReadSolver.solve(on: s, ball: ball, cup: cup, pastM: past))
        XCTAssertGreaterThan(r.startLineRad, 0.01)
        XCTAssertGreaterThan(r.aimOffsetM, 0.05)
        // Rolled for real with the cup, the read drops.
        let holed = fine.simulate(on: s, from: ball, launchSpeedMps: r.launchSpeedMps, directionRad: r.directionRad, cup: cup)
        XCTAssertEqual(holed.outcome, .holed)
        // With the cup covered, it stops about a foot past.
        let open = fine.simulate(on: s, from: ball, launchSpeedMps: r.launchSpeedMps, directionRad: r.directionRad)
        XCTAssertEqual((open.finalPosition - cup).length, past, accuracy: 0.03)
    }

    func testReadsOnGeneratedGreensHole() throws {
        let course = Course.generated(seed: 4, holes: 6)
        for (i, hole) in course.holes.enumerated() {
            let g = course.green(for: hole)
            let cup = g.cups[hole.cupIndex]
            guard let r = ReadSolver.solve(green: g, ball: hole.start, cup: cup) else {
                XCTFail("hole \(i + 1): no read")
                continue
            }
            let roll = fine.simulate(on: g, from: hole.start, launchSpeedMps: r.launchSpeedMps, directionRad: r.directionRad, cup: cup)
            XCTAssertEqual(roll.outcome, .holed, "hole \(i + 1)")
            // The rule of thumb from rise alone stays close to the solved feel (break adds a little path).
            let rule = FeelDistance.playsLikeM(pathM: r.distanceM + r.pastM, riseM: r.riseM, stimpFt: g.stimpFt)
            XCTAssertEqual(r.feelM, rule, accuracy: max(0.3, 0.08 * r.distanceM), "hole \(i + 1)")
        }
    }

    /// Build 47's snapshot run trapped: a ball left in the collar after a long putt, the solver
    /// grew its trial speed past 10 m/s and the roll left the map until a coordinate overflowed.
    func testBallOffTheGreenEdgeDoesNotTrap() {
        let course = Course.generated(seed: 4, holes: 3)
        for h in course.holes {
            let g = course.green(for: h)
            let cup = g.cups[h.cupIndex]
            // Every outline point pushed 0.9 m outward from the cup.
            for p in stride(from: 0, to: g.outline.count, by: max(1, g.outline.count / 12)).map({ g.outline[$0] }) {
                let out = p + (p - cup).normalized * 0.9
                _ = ReadSolver.solve(green: g, ball: out, cup: cup)
            }
            let r = RollSimulator().simulate(on: g, from: h.start, launchSpeedMps: 60, directionRad: 0.3)
            XCTAssertTrue(r.finalPosition.x.isFinite && r.finalPosition.y.isFinite)
            XCTAssertLessThan((r.finalPosition - h.start).length, 201)
            _ = g.heights.sample(Vec2(.nan, .infinity))
        }
    }
}
