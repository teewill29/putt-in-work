import XCTest
@testable import PuttCore

final class GreenSpeedTests: XCTestCase {
    func testStimp10RollingResistance() {
        // PHYSICS.md: stimp 10 gives a_r ≈ 0.549 m/s².
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        XCTAssertEqual(aR, 1.83 * 1.83 / (2 * 3.048), accuracy: 1e-12)
        XCTAssertEqual(aR, 0.549, accuracy: 0.001)
    }

    func testStimpRoundTrip() {
        for stimp in stride(from: 8.0, through: 13.0, by: 0.5) {
            let aR = GreenSpeed.rollingResistanceMps2(stimpFt: stimp)
            XCTAssertEqual(GreenSpeed.stimpFt(rollingResistanceMps2: aR), stimp, accuracy: 1e-9)
        }
    }

    func testStimpBallRollsStimpDistance() {
        // The definition: a ball released at v_s rolls S feet.
        for stimp in [8.0, 10.0, 13.0] {
            let roll = FlatRoll(stimpFt: stimp)
            let d = roll.stopDistanceM(launchSpeedMps: Physics.stimpReleaseSpeedMps)
            XCTAssertEqual(Units.feet(fromMeters: d), stimp, accuracy: 1e-9)
        }
    }
}

final class FlatRollTests: XCTestCase {
    func testTwentyFootPuttOnStimp10() {
        // PHYSICS.md: a 20 ft putt on stimp 10 needs about 2.59 m/s.
        let roll = FlatRoll(stimpFt: 10)
        let v = roll.launchSpeedMps(forDistanceM: Units.meters(fromFeet: 20))
        XCTAssertEqual(v, 2.587, accuracy: 0.002)
    }

    func testDistanceSpeedInverse() {
        let roll = FlatRoll(stimpFt: 11)
        for v in stride(from: 0.3, through: 4.0, by: 0.1) {
            let d = roll.stopDistanceM(launchSpeedMps: v)
            XCTAssertEqual(roll.launchSpeedMps(forDistanceM: d), v, accuracy: 1e-12)
        }
    }

    func testTimeAndDistanceConsistent() {
        let roll = FlatRoll(stimpFt: 10)
        let v0 = 2.0
        let tStop = roll.timeToStopSec(launchSpeedMps: v0)
        XCTAssertEqual(roll.speedMps(launchSpeedMps: v0, atTimeSec: tStop), 0, accuracy: 1e-12)
        XCTAssertEqual(roll.distanceM(launchSpeedMps: v0, atTimeSec: tStop), roll.stopDistanceM(launchSpeedMps: v0), accuracy: 1e-12)
        // Clamped after stopping.
        XCTAssertEqual(roll.distanceM(launchSpeedMps: v0, atTimeSec: tStop + 5), roll.stopDistanceM(launchSpeedMps: v0), accuracy: 1e-12)
        XCTAssertEqual(roll.speedMps(launchSpeedMps: v0, atTimeSec: tStop + 5), 0)
    }

    func testZeroAndNegativeSpeed() {
        let roll = FlatRoll(stimpFt: 10)
        XCTAssertEqual(roll.stopDistanceM(launchSpeedMps: 0), 0)
        XCTAssertEqual(roll.stopDistanceM(launchSpeedMps: -1), 0)
        XCTAssertEqual(roll.timeToStopSec(launchSpeedMps: -1), 0)
    }
}

final class RollSimulatorTests: XCTestCase {
    let sim = RollSimulator()

    /// PHYSICS.md §9: simulated distance matches v0²/(2·a_r) within 0.5% for 0.3–4 m/s.
    func testFlatDistanceMatchesAnalytic() {
        for stimp in [8.0, 10.0, 13.0] {
            let surface = FlatSurface(stimpFt: stimp)
            let roll = FlatRoll(stimpFt: stimp)
            for v0 in stride(from: 0.3, through: 4.0, by: 0.1) {
                let r = sim.simulate(on: surface, from: .zero, launchSpeedMps: v0, directionRad: 0)
                XCTAssertEqual(r.outcome, .stopped)
                let expected = roll.stopDistanceM(launchSpeedMps: v0)
                let relErr = abs(r.finalPosition.length - expected) / expected
                XCTAssertLessThan(relErr, 0.005, "stimp \(stimp) v0 \(v0): sim \(r.finalPosition.length) vs \(expected)")
                // The stop rule ends the roll once speed < 5 mm/s, up to stopSpeed/a_r early.
                let stopSlackSec = Physics.stopSpeedMps / roll.rollingResistanceMps2 + sim.timeStepSec
                XCTAssertEqual(r.durationSec, roll.timeToStopSec(launchSpeedMps: v0), accuracy: stopSlackSec)
            }
        }
    }

    func testFlatRollKeepsDirection() {
        let surface = FlatSurface(stimpFt: 10)
        let angle = Units.radians(fromDegrees: 37)
        let r = sim.simulate(on: surface, from: Vec2(1, -2), launchSpeedMps: 2.0, directionRad: angle)
        let d = r.finalPosition - Vec2(1, -2)
        XCTAssertEqual(atan2(d.y, d.x), angle, accuracy: 1e-9)
        XCTAssertEqual(r.pathLengthM, d.length, accuracy: 1e-9)
    }

    func testSamplesAreOrderedAndMatchAnalytic() {
        let surface = FlatSurface(stimpFt: 10)
        let roll = FlatRoll(stimpFt: 10)
        let v0 = 2.5
        let r = sim.simulate(on: surface, from: .zero, launchSpeedMps: v0, directionRad: 0)
        XCTAssertGreaterThan(r.samples.count, 100)
        for (a, b) in zip(r.samples, r.samples.dropFirst()) {
            XCTAssertLessThanOrEqual(a.timeSec, b.timeSec)
            XCTAssertLessThanOrEqual(a.position.x, b.position.x + 1e-12)
        }
        for s in r.samples {
            XCTAssertEqual(s.position.x, roll.distanceM(launchSpeedMps: v0, atTimeSec: s.timeSec), accuracy: 1e-6)
        }
        XCTAssertEqual(r.samples.last?.velocity, .zero)
    }

    func testZeroSpeedStaysPut() {
        let r = sim.simulate(on: FlatSurface(stimpFt: 10), from: Vec2(3, 4), launchSpeedMps: 0, directionRad: 0)
        XCTAssertEqual(r.outcome, .stopped)
        XCTAssertEqual(r.finalPosition, Vec2(3, 4))
        XCTAssertEqual(r.durationSec, 0)
    }

    func testTimeOut() {
        let short = RollSimulator(maxDurationSec: 0.5)
        let r = short.simulate(on: FlatSurface(stimpFt: 10), from: .zero, launchSpeedMps: 3, directionRad: 0)
        XCTAssertEqual(r.outcome, .timedOut)
        XCTAssertEqual(r.durationSec, 0.5, accuracy: 0.002)
    }
}

final class UnitsTests: XCTestCase {
    func testConversions() {
        XCTAssertEqual(Units.meters(fromFeet: 1), 0.3048, accuracy: 1e-15)
        XCTAssertEqual(Units.inches(fromMeters: 0.0254), 1, accuracy: 1e-12)
        XCTAssertEqual(Units.feetPerSecond(fromMps: 1.83), 6.0, accuracy: 0.01)
        XCTAssertEqual(Units.degrees(fromRadians: .pi), 180, accuracy: 1e-12)
        XCTAssertEqual(Units.radians(fromDegrees: 90), .pi / 2, accuracy: 1e-12)
    }
}
