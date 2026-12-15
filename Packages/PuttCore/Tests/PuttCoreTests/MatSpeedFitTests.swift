import XCTest
@testable import PuttCore

final class MatSpeedFitTests: XCTestCase {
    func testRecoversStimpFromExactPutts() throws {
        let roll = FlatRoll(stimpFt: 9.5)
        let samples = [0.8, 1.1, 1.4, 1.7].map { MeasuredRoll(speedMps: $0, restDistanceM: roll.stopDistanceM(launchSpeedMps: $0)) }
        let fit = try XCTUnwrap(MatSpeedFit.fit(samples))
        XCTAssertEqual(fit.stimpFt, 9.5, accuracy: 1e-9)
        XCTAssertEqual(fit.count, 4)
        XCTAssertLessThan(fit.rmsRelativeError, 1e-12)
    }

    func testSkidThenRollStillFits() throws {
        // Ball launched sliding with no spin: kinetic friction until v = 5/7 v0, then rolling resistance.
        let mu = 0.4, g = 9.81, aRoll = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        func rest(_ v0: Double) -> Double {
            let v1 = 5.0 / 7.0 * v0
            let skid = (v0 * v0 - v1 * v1) / (2 * mu * g)  // sliding: decel μg
            return skid + v1 * v1 / (2 * aRoll)
        }
        let samples = [0.7, 1.0, 1.3, 1.6, 1.9].map { MeasuredRoll(speedMps: $0, restDistanceM: rest($0)) }
        let fit = try XCTUnwrap(MatSpeedFit.fit(samples))
        XCTAssertLessThan(fit.rmsRelativeError, 1e-9, "skid + roll still scales with v²")
        XCTAssertLessThan(fit.stimpFt, 10, "the skid makes the surface read slower than its rolling speed")
    }

    func testNoisyTapeReadings() throws {
        let roll = FlatRoll(stimpFt: 11)
        var rng = SplitMix(seed: 7)
        var samples: [MeasuredRoll] = []
        for _ in 0..<12 {
            let v = 0.7 + 1.1 * rng.unit()
            let d = roll.stopDistanceM(launchSpeedMps: v) + Units.meters(fromInches: 0.5) * (2 * rng.unit() - 1)
            samples.append(MeasuredRoll(speedMps: v, restDistanceM: d))
        }
        let fit = try XCTUnwrap(MatSpeedFit.fit(samples))
        XCTAssertEqual(fit.stimpFt, 11, accuracy: 0.15)
        XCTAssertLessThan(fit.rmsRelativeError, 0.03)
        XCTAssertEqual(fit.residualsM.count, 12)
        XCTAssertEqual(fit.perPuttResistanceMps2.count, 12)
    }

    func testCameraSpeedBiasFoldsIntoStimp() throws {
        // A camera reading 1% fast still predicts the finish exactly: the bias moves into the mat speed.
        let roll = FlatRoll(stimpFt: 10)
        let samples = [0.8, 1.2, 1.6].map { MeasuredRoll(speedMps: $0 * 1.01, restDistanceM: roll.stopDistanceM(launchSpeedMps: $0)) }
        let fit = try XCTUnwrap(MatSpeedFit.fit(samples))
        XCTAssertLessThan(fit.rmsRelativeError, 1e-9)
        XCTAssertEqual(fit.roll.stopDistanceM(launchSpeedMps: 1.01), roll.stopDistanceM(launchSpeedMps: 1), accuracy: 1e-9)
    }

    func testNeedsTwoGoodSamples() {
        XCTAssertNil(MatSpeedFit.fit([]))
        XCTAssertNil(MatSpeedFit.fit([MeasuredRoll(speedMps: 1, restDistanceM: 1.5)]))
        XCTAssertNil(MatSpeedFit.fit([MeasuredRoll(speedMps: 1, restDistanceM: 1.5), MeasuredRoll(speedMps: 0, restDistanceM: 1)]))
    }

    func testBackOfBallReading() {
        XCTAssertEqual(MeasuredRoll.restDistanceM(toBackOfBallM: 1.0), 1.0 + Ball.radiusM, accuracy: 1e-12)
    }

    func testBundleKeepsRestDistanceAndReadsOldFiles() throws {
        var b = try BundleSample.make()
        XCTAssertNil(b.measuredRestDistanceM)
        b.measuredRestDistanceM = 1.234
        let back = try ShotBundle.decode(b.jsonData())
        XCTAssertEqual(back.measuredRestDistanceM, 1.234)
        // A bundle written before the field existed still decodes.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: b.jsonData()) as? [String: Any])
        json.removeValue(forKey: "measuredRestDistanceM")
        let old = try ShotBundle.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.measuredRestDistanceM)
    }
}

private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

enum BundleSample {
    static func make() throws -> ShotBundle {
        let mat = try BallTrackerTests.matCalibration(BallTrackerTests.camera())
        let report = ShotReport(address: nil, points: [], measurement: nil, rejection: "Re-hit: test")
        return ShotBundle(createdAt: Date(timeIntervalSince1970: 0), appBuild: "t", cameraName: "t", cameraMode: "t",
                          deliveredFps: nil, droppedFrames: nil, lens: BallTrackerTests.lens, mat: mat,
                          roi: PixelBox(x: 0, y: 0, width: 2, height: 2), ballRadiusPx: 20, report: report)
    }
}
