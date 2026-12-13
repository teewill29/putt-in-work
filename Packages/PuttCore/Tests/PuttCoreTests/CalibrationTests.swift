import XCTest
@testable import PuttCore

    /// Board corners seen through a pinhole (f = 1000 px, center 960, 540) with the board tilted
/// by `ax` about its x axis and `ay` about its y axis, centered at (sx, sy) meters, `d` away.
func tiltedBoard(ax: Double, ay: Double, sx: Double = 0, sy: Double = 0, d: Double = 0.6) -> [Vec2] {
    (0..<6).flatMap { j in (0..<9).map { i -> Vec2 in
        let bx = (Double(i) - 4) * 0.025, by = (Double(j) - 2.5) * 0.025
        let y1 = by * cos(ax), z1 = by * sin(ax)
        let x2 = bx * cos(ay) + z1 * sin(ay), z2 = -bx * sin(ay) + z1 * cos(ay)
        let X = x2 + sx, Y = y1 + sy, Z = z2 + d
        return Vec2(1000 * X / Z + 960, 1000 * Y / Z + 540)
    } }
}

final class CalibrationCollectorTests: XCTestCase {
    let board = CheckerboardSpec.standard(squareSizeM: 0.02)

    /// Axis-aligned board corners: top-left inner corner at `origin`, `step` px apart.
    func corners(origin: Vec2, step: Double = 30) -> [Vec2] {
        (0..<6).flatMap { j in (0..<9).map { i in origin + Vec2(Double(i) * step, Double(j) * step) } }
    }

    func makeCollector() -> CalibrationViewCollector {
        CalibrationViewCollector(width: 1920, height: 1080, board: board)
    }

    /// Feeds the same board for `sec` seconds at 15 detections/s with tiny jitter.
    func hold(_ c: inout CalibrationViewCollector, _ pts: [Vec2], from t0: Double, sec: Double = 0.6)
        -> (CalibrationViewCollector.Observation, Double) {
        var t = t0, last = CalibrationViewCollector.Observation.noBoard
        var k = 0
        while t < t0 + sec {
            let jitter = Vec2(k % 2 == 0 ? 0.3 : -0.3, 0)
            last = c.observe(corners: pts.map { $0 + jitter }, timestampSec: t)
            if last == .capture { return (last, t) }
            t += 1.0 / 15
            k += 1
        }
        return (last, t)
    }

    func testCapturesOnlyAfterHoldingStill() {
        var c = makeCollector()
        let pts = corners(origin: Vec2(400, 300))
        XCTAssertEqual(c.observe(corners: pts, timestampSec: 0), .moving)  // nothing to compare yet
        if case .holding = c.observe(corners: pts, timestampSec: 0.1) {} else { XCTFail("expected holding") }
        guard case .holding(let progress) = c.observe(corners: pts, timestampSec: 0.2) else { return XCTFail() }
        XCTAssertEqual(progress, 0.8, accuracy: 1e-9)
        XCTAssertEqual(c.observe(corners: pts, timestampSec: 0.3), .capture)
    }

    func testMovementResetsHold() {
        var c = makeCollector()
        let pts = corners(origin: Vec2(400, 300))
        _ = c.observe(corners: pts, timestampSec: 0)
        _ = c.observe(corners: pts, timestampSec: 0.2)
        let moved = pts.map { $0 + Vec2(5, 0) }
        XCTAssertEqual(c.observe(corners: moved, timestampSec: 0.3), .moving)
        XCTAssertEqual(c.lastMotionPxPerSec ?? 0, 50, accuracy: 1e-9)
        if case .holding = c.observe(corners: moved, timestampSec: 0.4) {} else { XCTFail("hold should restart") }
    }

    /// A board held close to the camera shakes by a pixel or so; slow detection spaces frames out.
    func testHandTremorAndSlowDetectionStillCapture() {
        var c = makeCollector()
        let pts = corners(origin: Vec2(400, 300))
        var t = 0.0, got = false
        for k in 0..<10 {
            let shake = Vec2(k % 2 == 0 ? 0.6 : -0.6, k % 3 == 0 ? 0.5 : -0.4)  // ~1.2 px between detections
            if c.observe(corners: pts.map { $0 + shake }, timestampSec: t) == .capture { got = true; break }
            t += 0.35  // a slow Mac
        }
        XCTAssertTrue(got)
    }

    /// A slow drift above the speed limit never counts as still.
    func testSteadyDriftIsMotion() {
        var c = makeCollector()
        var t = 0.0
        for k in 0..<20 {
            let obs = c.observe(corners: corners(origin: Vec2(400 + 3 * Double(k), 300)), timestampSec: t)
            XCTAssertNotEqual(obs, .capture)
            t += 0.1  // 3 px per 0.1 s = 30 px/s
        }
    }

    func testGapOrLostBoardResetsHold() {
        var c = makeCollector()
        let pts = corners(origin: Vec2(400, 300))
        _ = c.observe(corners: pts, timestampSec: 0)
        _ = c.observe(corners: pts, timestampSec: 0.2)
        XCTAssertEqual(c.observe(corners: pts, timestampSec: 1.5), .moving)  // 1.3 s gap
        XCTAssertEqual(c.observe(corners: nil, timestampSec: 1.6), .noBoard)
        XCTAssertNil(c.lastMotionPxPerSec)
        XCTAssertEqual(c.observe(corners: Array(pts.prefix(10)), timestampSec: 1.7), .noBoard)
    }

    /// After a capture, moving to a new spot and holding there captures again.
    func testCapturesAgainAfterMoving() {
        var c = makeCollector()
        var t = 0.0
        var captures = 0
        for spot in 0..<4 {
            let pts = corners(origin: Vec2(300 + 250 * Double(spot), 300 + 100 * Double(spot % 2)))
            for _ in 0..<8 {
                if c.observe(corners: pts, timestampSec: t) == .capture { captures += 1; c.accept(pts) }
                t += 0.15
            }
        }
        XCTAssertEqual(captures, 4)
        XCTAssertEqual(c.views.count, 4)
    }

    func testReversedNumberingIsNotMovement() {
        var c = makeCollector()
        let pts = corners(origin: Vec2(400, 300))
        _ = c.observe(corners: pts, timestampSec: 0)
        if case .holding = c.observe(corners: pts.reversed(), timestampSec: 0.1) {} else { XCTFail("flip is not motion") }
    }

    func testAcceptsNewViewsAndRejectsDuplicates() {
        var c = makeCollector()
        let a = corners(origin: Vec2(400, 300))
        XCTAssertTrue(c.accept(a))
        XCTAssertEqual(c.views.count, 1)
        // Same spot, slightly shifted, numbered the other way: a duplicate.
        XCTAssertFalse(c.accept(a.map { $0 + Vec2(10, 5) }.reversed()))
        // After a capture the same hold doesn't capture again.
        let (obs, _) = hold(&c, a, from: 0)
        XCTAssertEqual(obs, .alreadyHave)
        // Far enough away (one outer corner moves > 4% of width = 77 px): new.
        XCTAssertTrue(c.accept(corners(origin: Vec2(500, 300))))
        XCTAssertEqual(c.views.count, 2)
    }

    func testTiltCountsAsNew() {
        var c = makeCollector()
        XCTAssertTrue(c.accept(corners(origin: Vec2(800, 400))))
        // Same center, foreshortened along x (board tilted): outer corners move ~60 px...
        let tilted = corners(origin: Vec2(800, 400)).map { p in Vec2(920 + (p.x - 920) * 0.6, p.y) }
        XCTAssertFalse(c.accept(tilted))  // ... which is below the novelty threshold
        let moreTilt = corners(origin: Vec2(800, 400)).map { p in Vec2(920 + (p.x - 920) * 0.3, p.y) }
        XCTAssertTrue(c.accept(moreTilt))
    }

    func testReachingANewCellIsAlwaysNew() {
        var c = makeCollector()
        XCTAssertTrue(c.accept(corners(origin: Vec2(10, 10))))
        // A 70 px shift is below the novelty threshold (77 px) but reaches the next cell row.
        let edge = corners(origin: Vec2(10, 10)).map { $0 + Vec2(0, 70) }
        XCTAssertTrue(edge.contains { c.cell(of: $0).map { !c.coveredCells[$0] } ?? false })
        XCTAssertTrue(c.accept(edge))
    }

    func tilted(ax: Double, ay: Double, sx: Double = 0, sy: Double = 0, d: Double = 0.6) -> [Vec2] {
        tiltedBoard(ax: ax, ay: ay, sx: sx, sy: sy, d: d)
    }

    func testTiltCue() {
        let c = makeCollector()
        let flat = c.tilt(tilted(ax: 0, ay: 0))
        XCTAssertEqual(flat.leftRight, 0, accuracy: 1e-9)
        XCTAssertEqual(flat.topBottom, 0, accuracy: 1e-9)
        // Rotating about the board's y axis foreshortens left vs right; 30° at 0.6 m is well over the cue.
        let yTilt = c.tilt(tilted(ax: 0, ay: 0.5))
        XCTAssertGreaterThan(abs(yTilt.leftRight), 0.05)
        XCTAssertLessThan(abs(yTilt.topBottom), 0.02)
        let xTilt = c.tilt(tilted(ax: 0.5, ay: 0))
        XCTAssertGreaterThan(abs(xTilt.topBottom), 0.05)
        XCTAssertLessThan(abs(xTilt.leftRight), 0.02)
        // Off-center flat boards are not "tilted".
        let off = c.tilt(tilted(ax: 0, ay: 0, sx: 0.2, sy: 0.1))
        XCTAssertLessThan(max(abs(off.leftRight), abs(off.topBottom)), 0.02)
    }

    /// Plenty of views and full coverage, all facing the camera: not ready (focal length unknown).
    func testFlatViewsAreNotEnough() {
        var c = makeCollector()
        for gy in 0..<5 {
            for gx in 0..<8 {
                c.accept(corners(origin: Vec2(Double(gx) * (1920 - 241) / 7, Double(gy) * (1080 - 151) / 4)))
            }
        }
        XCTAssertEqual(c.coverage, 1.0, accuracy: 1e-12)
        XCTAssertEqual(c.status, .needTilt(leftRight: 0, topBottom: 0, need: 3))
        XCTAssertFalse(c.isFull)
        // Three tilts each way finish it. Tilted views are new even where the area is covered.
        for k in 0..<3 {
            XCTAssertTrue(c.accept(tilted(ax: 0, ay: k % 2 == 0 ? 0.5 : -0.5, sx: 0.05 * Double(k))))
            XCTAssertTrue(c.accept(tilted(ax: k % 2 == 0 ? 0.5 : -0.5, ay: 0, sy: 0.04 * Double(k))))
        }
        XCTAssertEqual(c.status, .ready)
    }

    func testCoverageAndStatus() {
        var c = makeCollector()
        XCTAssertEqual(c.status, .needViews(have: 0, need: 15))
        // Sweep a 240x150 px board over a grid that reaches every cell.
        var n = 0
        for gy in 0..<5 {
            for gx in 0..<8 {
                let o = Vec2(Double(gx) * (1920 - 241) / 7, Double(gy) * (1080 - 151) / 4)
                if c.accept(corners(origin: o)) { n += 1 }
            }
        }
        XCTAssertEqual(c.views.count, n)
        XCTAssertEqual(c.coverage, 1.0, accuracy: 1e-12)
        XCTAssertEqual(c.status, .needTilt(leftRight: 0, topBottom: 0, need: 3))
        for k in 0..<3 {
            c.accept(tilted(ax: 0, ay: k % 2 == 0 ? 0.5 : -0.5, sx: 0.05 * Double(k)))
            c.accept(tilted(ax: k % 2 == 0 ? 0.5 : -0.5, ay: 0, sy: 0.04 * Double(k)))
        }
        XCTAssertEqual(c.status, .ready)
        XCTAssertTrue(c.isFull)
        XCTAssertFalse(c.accept(corners(origin: Vec2(900, 500), step: 20)))  // full: no more views
        c.removeAll()
        XCTAssertEqual(c.views.count, 0)
        XCTAssertEqual(c.coverage, 0)
    }

    func testNeedsCoverageEvenWithManyViews() {
        var c = makeCollector()
        // Many views, all in the middle of the frame.
        for i in 0..<20 { c.accept(corners(origin: Vec2(700 + Double(i % 5) * 80, 400 + Double(i / 5) * 80))) }
        XCTAssertGreaterThanOrEqual(c.views.count, 15)
        if case .needCoverage(let cov) = c.status { XCTAssertLessThan(cov, 0.85) } else { XCTFail("\(c.status)") }
    }

    func testCellMapping() {
        let c = makeCollector()
        XCTAssertEqual(c.cell(of: Vec2(0, 0)), 0)
        XCTAssertEqual(c.cell(of: Vec2(1919, 1079)), 39)
        XCTAssertEqual(c.cell(of: Vec2(240, 0)), 1)
        XCTAssertNil(c.cell(of: Vec2(-3, 10)))
        XCTAssertNil(c.cell(of: Vec2(10, 1080)))
    }
}

final class LensCalibrationRecordTests: XCTestCase {
    func testQualityBands() {
        XCTAssertEqual(CalibrationQuality(rmsPx: 0.2), .good)
        XCTAssertEqual(CalibrationQuality(rmsPx: 0.7), .fair)
        XCTAssertEqual(CalibrationQuality(rmsPx: 1.3), .poor)
        XCTAssertEqual(CalibrationQuality(rmsPx: .nan), .poor)
        XCTAssertFalse(CalibrationQuality.poor.usable)
        XCTAssertTrue(CalibrationQuality.fair.usable)
    }

    func testJSONRoundTripAndApplicability() throws {
        let lens = LensIntrinsics(model: .standard, width: 1920, height: 1080,
                                  K: [1400, 0, 960, 0, 1400, 540, 0, 0, 1], distortion: [0.1, -0.2, 0, 0, 0.1])!
        let cal = LensCalibration(intrinsics: lens, rmsPx: 0.31, perViewRmsPx: [0.3, 0.32], board: .standard(squareSizeM: 0.0199),
                                  coverage: 0.9, cameraName: "iPhone 15 Camera", cameraID: "ABC-123",
                                  createdAt: Date(timeIntervalSince1970: 1_800_000_000), viewsPx: [[1, 2], [3, 4]],
                                  droppedViews: 1)
        let back = try LensCalibration.decode(try cal.jsonData())
        XCTAssertEqual(back, cal)
        XCTAssertEqual(back.quality, .good)
        XCTAssertTrue(back.applies(toCameraID: "ABC-123", width: 1920, height: 1080))
        XCTAssertFalse(back.applies(toCameraID: "ABC-123", width: 1920, height: 1440))
        XCTAssertFalse(back.applies(toCameraID: "XYZ", width: 1920, height: 1080))
        XCTAssertFalse(back.isUsable)  // 2 views
        var many = back
        many.viewsPx = Array(repeating: [1, 2], count: 15)
        XCTAssertTrue(many.isUsable)
        many.rmsPx = 1.2
        XCTAssertFalse(many.isUsable)
        // Files written before focalStdPx existed still load.
        let old = String(data: try cal.jsonData(), encoding: .utf8)!.replacingOccurrences(of: "\"focalStdPx\"", with: "\"unusedKey\"")
        XCTAssertNoThrow(try LensCalibration.decode(Data(old.utf8)))
        XCTAssertTrue(String(data: try cal.jsonData(), encoding: .utf8)!.contains("\"createdAt\" : \"2027-01-15"))
    }

    func testRejectsNewerFormat() throws {
        let lens = LensIntrinsics(model: .fisheye, width: 100, height: 100, K: [50, 0, 50, 0, 50, 50, 0, 0, 1],
                                  distortion: [0, 0, 0, 0])!
        var cal = LensCalibration(intrinsics: lens, rmsPx: 0.2, perViewRmsPx: [], board: .standard(squareSizeM: 0.02),
                                  coverage: 1, cameraName: "", cameraID: "", createdAt: Date(), viewsPx: [], droppedViews: 0)
        cal.formatVersion = 99
        XCTAssertThrowsError(try LensCalibration.decode(try cal.jsonData()))
    }

    func testFileNameIsSafe() {
        XCTAssertEqual(LensCalibration.fileName(cameraID: "0x1420000005ac8600", width: 1920, height: 1080),
                       "lens-0x1420000005ac8600-1920x1080.json")
        XCTAssertEqual(LensCalibration.fileName(cameraID: "a/b:c d", width: 1, height: 2), "lens-a_b_c_d-1x2.json")
        XCTAssertEqual(LensCalibration.fileName(cameraID: "", width: 1, height: 2), "lens-camera-1x2.json")
    }

    func testOutliers() {
        XCTAssertEqual(CalibrationOutliers.indices(perViewRmsPx: [0.2, 0.25, 0.22, 1.9, 0.21, 0.24]), [3])
        XCTAssertEqual(CalibrationOutliers.indices(perViewRmsPx: [0.2, 0.25, 0.22, 0.45, 0.21, 0.24]), [])  // under floor
        XCTAssertEqual(CalibrationOutliers.indices(perViewRmsPx: [0.2, 3, 0.2]), [])  // too few to judge
        // Never more than 20%: 10 views, 4 bad → drop the worst 2.
        let r = CalibrationOutliers.indices(perViewRmsPx: [0.2, 0.2, 0.2, 0.2, 0.2, 0.2, 2, 3, 4, 5])
        XCTAssertEqual(r, [8, 9])
        XCTAssertEqual(CalibrationOutliers.indices(perViewRmsPx: [0.2, 0.2, 0.2, 0.2, .nan, 0.2]), [4])
    }
}

final class CalibrationDuplicateTests: XCTestCase {
    /// A tilted view the collector still needs must not be a near-copy of one already taken
    /// (a real calibration had two pairs of near-identical views).
    func testTiltedNearDuplicateIsRejected() {
        var c = CalibrationViewCollector(width: 1920, height: 1080, board: .standard(squareSizeM: 0.02))
        let tilted = tiltedBoard(ax: 0, ay: 0.5)
        XCTAssertTrue(c.accept(tilted))
        XCTAssertFalse(c.accept(tilted.map { $0 + Vec2(3, -1) }))   // same pose, hand jitter
        XCTAssertTrue(c.accept(tilted.map { $0 + Vec2(60, 0) }))    // moved half the novelty distance
    }

    func testOldCalibrationNeedsRefit() {
        let lens = LensIntrinsics(model: .standard, width: 1920, height: 1080, K: [2500, 0, 960, 0, 2500, 540, 0, 0, 1],
                                  distortion: [0.05, 0, 0, 0, 0])!
        var cal = LensCalibration(intrinsics: lens, rmsPx: 0.5, perViewRmsPx: [], board: .standard(squareSizeM: 0.02),
                                  coverage: 1, cameraName: "", cameraID: "x", createdAt: Date(), viewsPx: [[1, 2]],
                                  droppedViews: 0)
        XCTAssertTrue(cal.needsRefit)  // fitVersion nil = 1
        cal.fitVersion = LensCalibration.currentFitVersion
        XCTAssertFalse(cal.needsRefit)
    }
}
