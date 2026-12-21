import Foundation
import XCTest
@testable import PuttCore

final class PutterTests: XCTestCase {
    func measurement(points: Int = 30, roll: Double? = 0.25, skidSec: Double? = 0.2, skidDecel: Double? = 3.4,
                     vS: Double = 2.5, fraction: Double = 0.72) -> ShotMeasurement {
        ShotMeasurement(speedMps: vS * fraction / ShotFit.rollFraction, directionRad: 0, impactTimeSec: 0, decelMps2: roll,
                        pointCount: points, spanSec: 0.5, lineRmsM: 0.001, alongRmsM: 0.001, skidDecelMps2: skidDecel,
                        skidSec: skidSec, rollSpeedMps: vS * fraction, extrapolatedSpeedMps: vS, rollEquivalentSpeedMps: vS * fraction)
    }

    func testOnlyMeasuredLaunchesTeach() {
        XCTAssertNotNil(LaunchSample.from(measurement(), at: Date()))
        XCTAssertNil(LaunchSample.from(measurement(points: 12), at: Date()), "short track: the profile was guessed")
        XCTAssertNil(LaunchSample.from(measurement(roll: nil), at: Date()), "skid through the whole view")
        XCTAssertNil(LaunchSample.from(measurement(skidSec: 0), at: Date()), "no skid seen")
        XCTAssertNil(LaunchSample.from(measurement(skidDecel: 9), at: Date()))
        XCTAssertNil(LaunchSample.from(measurement(fraction: 0.4), at: Date()))
    }

    func testProfileMovesFromStandardToMeasured() {
        var p = Putter(name: "Ping")
        XCTAssertEqual(p.profile, .standard)
        for _ in 0..<6 { p.learn(from: measurement(skidDecel: 4.4, fraction: 0.66)) }
        // Half way after priorWeight putts.
        XCTAssertEqual(p.profile.rollFraction, (0.66 + LaunchProfile.standard.rollFraction) / 2, accuracy: 1e-9)
        XCTAssertEqual(p.profile.skidDecelMps2, (4.4 + LaunchProfile.standard.skidDecelMps2) / 2, accuracy: 1e-9)
        for _ in 0..<100 { p.learn(from: measurement(skidDecel: 4.4, fraction: 0.66)) }
        XCTAssertEqual(p.samples.count, Putter.maxSamples)
        XCTAssertEqual(p.profile.rollFraction, 0.66, accuracy: 0.005)
        // One odd putt barely moves it (median).
        p.learn(from: measurement(skidDecel: 6.9, fraction: 0.89))
        XCTAssertEqual(p.profile.rollFraction, 0.66, accuracy: 0.005)
    }

    func testRackAssignsAndCycles() throws {
        var rack = PutterRack()
        let me = UUID(), bro = UUID()
        XCTAssertEqual(rack.putter(for: me).name, "Putter 1")
        let ping = try rack.add(name: "  Ping   Anser PLD ", for: me).get()
        XCTAssertEqual(ping.name, "Ping Anser PLD")
        XCTAssertEqual(rack.putter(for: me).id, ping.id)
        XCTAssertEqual(rack.putter(for: bro).name, "Putter 1")
        if case .success = rack.add(name: "ping anser pld") { XCTFail("duplicate name") }
        rack.cycle(for: bro)
        XCTAssertEqual(rack.putter(for: bro).id, ping.id)
        rack.cycle(for: bro)
        XCTAssertEqual(rack.putter(for: bro).name, "Putter 1")
        XCTAssertNoThrow(try rack.remove(ping.id).get())
        XCTAssertEqual(rack.putter(for: me).name, "Putter 1")
        if case .success = rack.remove(rack.putters[0].id) { XCTFail("the last putter stays") }
        let data = try JSONEncoder().encode(rack)
        XCTAssertEqual(try JSONDecoder().decode(PutterRack.self, from: data), rack)
    }

    /// The putter check: tape readings give the mat's speed with this putter, and the camera's
    /// own roll deceleration on the same putts.
    func testTapeFit() {
        var p = Putter(name: "Ping")
        let a = 0.25
        for (i, v) in [1.0, 1.4, 1.8, 2.2].enumerated() {
            p.addTape(TapeReading(time: Date(), rollOutSpeedMps: v, restM: v * v / (2 * a), cameraDecelMps2: i == 3 ? nil : 0.24))
        }
        let f = try! XCTUnwrap(p.tapeFit)
        XCTAssertEqual(f.rollingResistanceMps2, a, accuracy: 1e-9)
        XCTAssertEqual(f.rmsRelativeError, 0, accuracy: 1e-9)
        XCTAssertEqual(p.cameraDecelMps2, 0.24)
    }

    /// A profile is used where the camera didn't see the launch: a putter that keeps less of its
    /// speed rolls a short-tracked putt out less far; a well-tracked putt doesn't change.
    func testProfileOnlyChangesWhatWasntSeen() throws {
        let dir = ShortTrackTests.realShots.appendingPathComponent("2026-12-18-build80")
        let short = try ShotBundle.decode(Data(contentsOf: dir.appendingPathComponent("shot-001.json")))
        let long = try ShotBundle.decode(Data(contentsOf: dir.appendingPathComponent("shot-003.json")))
        let low = LaunchProfile(rollFraction: 0.65, skidDecelMps2: 3.65)
        let s0 = try short.refit().get(), s1 = try short.refit(profile: low).get()
        XCTAssertEqual(s1.rollSpeedMps! / s0.rollSpeedMps!, 0.65 / ShotFit.observedRollFraction, accuracy: 0.01)
        XCTAssertLessThan(s1.rollOutSpeedMps, s0.rollOutSpeedMps)
        let l0 = try long.refit().get(), l1 = try long.refit(profile: low).get()
        XCTAssertEqual(l1.rollOutSpeedMps, l0.rollOutSpeedMps, accuracy: 1e-9)
    }
}
