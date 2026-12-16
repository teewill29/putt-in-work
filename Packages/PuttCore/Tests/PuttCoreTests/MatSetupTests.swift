import Foundation
import XCTest
@testable import PuttCore
import PuttFixtures

/// A test camera looking down at the mat: world z up, mat plane z = 0. Independent of
/// PuttCore's pose and lens code (its own distortion inversion).
struct DownCamera {
    var fx = 2500.0, cx = 957.0, cy = 516.0
    var k1 = 0.072, k2 = -0.187
    var center = (x: 0.55, y: -0.30, z: 1.52)
    var tiltX = 0.025, tiltY = -0.02, yaw = 0.03
    let width = 1920, height = 1080

    /// Rows: camera axes in world coordinates.
    var rotation: [Double] {
        // Looking straight down: x_c = +x, y_c = −y, z_c = −z; then small tilts.
        let base = [1.0, 0, 0, 0, -1, 0, 0, 0, -1]
        func mul(_ a: [Double], _ b: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: 9)
            for i in 0..<3 {
                for j in 0..<3 {
                    var s = 0.0
                    for k in 0..<3 { s += a[i * 3 + k] * b[k * 3 + j] }
                    out[i * 3 + j] = s
                }
            }
            return out
        }
        let cx = cos(tiltX), sx = sin(tiltX), cy = cos(tiltY), sy = sin(tiltY), cz = cos(yaw), sz = sin(yaw)
        let rx: [Double] = [1, 0, 0, 0, cx, -sx, 0, sx, cx]
        let ry: [Double] = [cy, 0, sy, 0, 1, 0, -sy, 0, cy]
        let rz: [Double] = [cz, -sz, 0, sz, cz, 0, 0, 0, 1]
        return mul(mul(mul(rx, ry), rz), base)
    }

    var lens: LensIntrinsics {
        LensIntrinsics(model: .standard, width: width, height: height, K: [fx, 0, cx, 0, fx, cy, 0, 0, 1],
                       distortion: [k1, k2, 0, 0, 0])!
    }

    func project(_ x: Double, _ y: Double, _ z: Double = 0) -> Vec2 {
        let r = rotation
        let d = (x - center.x, y - center.y, z - center.z)
        let xc = r[0] * d.0 + r[1] * d.1 + r[2] * d.2
        let yc = r[3] * d.0 + r[4] * d.1 + r[5] * d.2
        let zc = r[6] * d.0 + r[7] * d.1 + r[8] * d.2
        let a = xc / zc, b = yc / zc
        let r2 = a * a + b * b, f = 1 + k1 * r2 + k2 * r2 * r2
        return Vec2(fx * a * f + cx, fx * b * f + cy)
    }

    func toPlane(_ u: Double, _ v: Double) -> (Double, Double)? {
        let xd = (u - cx) / fx, yd = (v - cy) / fx
        var a = xd, b = yd
        for _ in 0..<30 {
            let r2 = a * a + b * b, f = 1 + k1 * r2 + k2 * r2 * r2
            a = xd / f
            b = yd / f
        }
        let r = rotation
        // Ray direction in world = Rᵀ (a, b, 1).
        let dx = r[0] * a + r[3] * b + r[6], dy = r[1] * a + r[4] * b + r[7], dz = r[2] * a + r[5] * b + r[8]
        guard dz < -1e-9 else { return nil }
        let s = -center.z / dz
        return (center.x + s * dx, center.y + s * dy)
    }
}

/// The diagram's layout, in world meters (A–E), rotated a little on the floor.
func diagramCrosses() -> [Vec2] {
    let inch = 0.0254
    let rot = 0.05
    return [(4.0, 22.0), (42.0, 22.0), (42.0, 4.0), (4.0, 4.0), (23.0, 22.0)].map { p in
        let x = (p.0 - 23) * inch, y = (p.1 - 13) * inch
        return Vec2(0.55 + x * cos(rot) - y * sin(rot), -0.30 + x * sin(rot) + y * cos(rot))
    }
}

func renderMat(_ cam: DownCamera, crosses: [Vec2], widthM: Double = 0.024, armM: Double = 0.038,
               angleRad: Double = 0.05, noise: Double = 2.5) -> GrayImage {
    let specs = crosses.map { TapeCrossSpec(centerX: $0.x, centerY: $0.y, angleRad: angleRad, stripWidth: widthM, armLength: armM) }
    let regions = crosses.map { c -> (Int, Int, Int, Int) in
        let p = cam.project(c.x, c.y)
        let r = Int(max(110.0, armM * 4000))
        return (Int(p.x) - r, Int(p.y) - r, Int(p.x) + r, Int(p.y) + r)
    }
    let px = TapeCrossRenderer.render(width: cam.width, height: cam.height, crosses: specs, regions: regions,
                                      pixelToPlane: { cam.toPlane($0, $1) }, noiseSigma: noise)
    return GrayImage(width: cam.width, height: cam.height, bytesPerRow: cam.width, pixels: px)!
}

final class MeasuredLengthTests: XCTestCase {
    func testParsesTapeReadings() {
        let inch = 0.0254
        let cases: [(String, Double)] = [
            ("38 1/16", 38.0625), ("38-1/16", 38.0625), ("38.0625", 38.0625), ("38 1/16\"", 38.0625),
            ("38 1/16 in", 38.0625), ("3' 2 1/16\"", 38.0625), ("3 ft 2 1/16 in", 38.0625), ("38", 38),
            ("  20 3/8 ", 20.375), ("15/16", 0.9375),
        ]
        for (text, inches) in cases {
            XCTAssertEqual(MeasuredLength.meters(from: text) ?? -1, inches * inch, accuracy: 1e-9, text)
        }
        XCTAssertEqual(MeasuredLength.meters(from: "96.8 cm") ?? -1, 0.968, accuracy: 1e-9)
        XCTAssertEqual(MeasuredLength.meters(from: "968mm") ?? -1, 0.968, accuracy: 1e-9)
        for bad in ["", "abc", "38 1/0", "-3", "0", "38 1/16 2"] {
            XCTAssertNil(MeasuredLength.meters(from: bad), bad)
        }
    }

    func testFormatsInches() {
        XCTAssertEqual(MeasuredLength.inchesText(meters: 38.0625 * 0.0254), "38 1/16 in")
        XCTAssertEqual(MeasuredLength.inchesText(meters: 0.25 * 0.0254), "1/4 in")
        XCTAssertEqual(MeasuredLength.inchesText(meters: 12 * 0.0254), "12 in")
        XCTAssertEqual(MeasuredLength.feetInchesText(meters: 59.75 * 0.0254), "4 ft 11 3/4 in")
    }
}

final class MarkerLayoutTests: XCTestCase {
    static let pairs = [(0, 1), (0, 2), (0, 3), (0, 4), (1, 2), (1, 3), (1, 4), (2, 3), (2, 4), (3, 4)]

    func distances(_ pts: [Vec2]) -> [MeasuredDistance] { measuredDistances(pts) }
}

let crossPairs = [(0, 1), (0, 2), (0, 3), (0, 4), (1, 2), (1, 3), (1, 4), (2, 3), (2, 4), (3, 4)]

/// Tape readings of every pair, rounded to 1/16 in like a real tape.
func measuredDistances(_ pts: [Vec2], roundTo16th: Bool = true) -> [MeasuredDistance] {
        crossPairs.map { a, b in
            var d = (pts[a] - pts[b]).length
            if roundTo16th { d = (d / 0.0254 * 16).rounded() / 16 * 0.0254 }
            return MeasuredDistance(a: a, b: b, meters: d)
        }
}

extension MarkerLayoutTests {

    func testRecoversLayoutUpToReflection() throws {
        let truth = diagramCrosses()
        let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: distances(truth)).get()
        XCTAssertTrue(layout.isConsistent, "worst \(layout.worstM), cross-check \(layout.worstCrossCheckM)")
        XCTAssertLessThan(layout.worstM, 0.001)
        XCTAssertEqual(layout.positions[0].length, 0, accuracy: 1e-12)
        XCTAssertEqual(layout.positions[1].y, 0, accuracy: 1e-12)
        // Every recovered pairwise distance matches the truth to well under 1/16 in.
        for (a, b) in Self.pairs {
            XCTAssertEqual((layout.positions[a] - layout.positions[b]).length, (truth[a] - truth[b]).length, accuracy: 0.001)
        }
    }

    func testSloppyButHonestReadingsPass() throws {
        // Every reading off by up to ±1/16 in (worse than rounding): still consistent.
        var rng = FixtureRNG(seed: 3)
        var worst = 0.0, flagged = 0
        for _ in 0..<200 {
            let d = measuredDistances(diagramCrosses(), roundTo16th: false).map {
                MeasuredDistance(a: $0.a, b: $0.b, meters: $0.meters + (rng.uniform() * 2 - 1) * 0.0254 / 16)
            }
            let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: d).get()
            worst = max(worst, layout.worstCrossCheckSigma)
            if !layout.isConsistent { flagged += 1 }
        }
        XCTAssertEqual(flagged, 0, "worst cross-check \(worst) sigma")
    }

    func testFlagsTheMismeasuredPair() throws {
        var d = distances(diagramCrosses())
        d[1].meters += 0.25 * 0.0254  // A–C off by 1/4 in
        let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: d).get()
        XCTAssertFalse(layout.isConsistent)
        XCTAssertEqual(layout.suspect, 1)
        XCTAssertEqual(layout.suspectErrorM ?? 0, 0.25 * 0.0254, accuracy: 0.001)
    }

    /// Some readings the other distances can't pin down; the image catches those (the crosses
    /// stop fitting a flat mat). Together, a 1/4 in misread anywhere is caught.
    func testEveryQuarterInchMisreadIsCaught() throws {
        let cam = DownCamera()
        let truth = diagramCrosses()
        let px = truth.map { cam.project($0.x, $0.y) }
        for k in 0..<10 {
            for sign in [-1.0, 1.0] {
                var d = measuredDistances(truth)
                d[k].meters += sign * 0.25 * 0.0254
                let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: d).get()
                if !layout.isConsistent {
                    XCTAssertNotNil(layout.suspect)
                    continue
                }
                let mat = try MatCalibration.solve(layout: layout, crossesPx: px, lens: cam.lens, lensCreatedAt: Date(),
                                                   cameraID: "t", cameraName: "t", createdAt: Date()).get()
                XCTAssertNotEqual(mat.quality, .good, "pair \(k) \(sign): \(mat.reprojectionRmsPx) px")
            }
        }
    }

    func testRejectsIncompleteInput() {
        let d = Array(distances(diagramCrosses()).dropLast())
        guard case .failure = MarkerLayoutSolver.solve(markerCount: 5, distances: d) else { return XCTFail() }
    }
}

final class TapeCrossFinderTests: XCTestCase {
    func testFindsCrossesToSubPixel() throws {
        let cam = DownCamera()
        let truth = diagramCrosses()
        let img = renderMat(cam, crosses: truth)
        let offsets = [Vec2(18, -12), Vec2(-25, 8), Vec2(5, 22), Vec2(-14, -19), Vec2(0, 0)]
        for (k, c) in truth.enumerated() {
            let p = cam.project(c.x, c.y)
            let found = try TapeCrossFinder.find(in: img, near: p + offsets[k]).get()
            let err = (found.centerPx - p).length
            XCTAssertLessThan(err, 0.15, "cross \(k): error \(err) px, rms \(found.lineRmsPx)")
            XCTAssertTrue(found.armSamples.allSatisfy { $0 >= 10 }, "\(found.armSamples)")
        }
    }

    func testWideTapeAndOddAngle() throws {
        let cam = DownCamera()
        let c = diagramCrosses()[2]
        let img = renderMat(cam, crosses: [c], widthM: 0.048, armM: 0.06, angleRad: 0.6)
        let p = cam.project(c.x, c.y)
        let found = try TapeCrossFinder.find(in: img, near: p + Vec2(10, 10)).get()
        XCTAssertLessThan((found.centerPx - p).length, 0.15)
    }

    func testRejectsNonCrossAndEmptyMat() {
        let cam = DownCamera()
        let c = diagramCrosses()[0]
        var spec = TapeCrossSpec(centerX: c.x, centerY: c.y, angleRad: 0.1, stripWidth: 0.024, armLength: 0.038)
        spec.arms = [true, true, false, true]  // a T: strip 1 has only one arm
        let p = cam.project(c.x, c.y)
        let px = TapeCrossRenderer.render(width: 1920, height: 1080, crosses: [spec],
                                          regions: [(Int(p.x) - 110, Int(p.y) - 110, Int(p.x) + 110, Int(p.y) + 110)],
                                          pixelToPlane: { cam.toPlane($0, $1) })
        let img = GrayImage(width: 1920, height: 1080, bytesPerRow: 1920, pixels: px)!
        guard case .failure = TapeCrossFinder.find(in: img, near: p) else { return XCTFail("T accepted") }
        guard case .failure = TapeCrossFinder.find(in: img, near: Vec2(960, 540)) else { return XCTFail("empty mat accepted") }
    }
}

final class MatCalibrationTests: XCTestCase {
    func testEndToEndMeasurementsFromCrosses() throws {
        let cam = DownCamera()
        let truth = diagramCrosses()
        let img = renderMat(cam, crosses: truth)
        let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: measuredDistances(truth)).get()
        let found = try truth.map { c -> Vec2 in
            try TapeCrossFinder.find(in: img, near: cam.project(c.x, c.y) + Vec2(12, -9), lens: cam.lens).get().centerPx
        }
        let mat = try MatCalibration.solve(layout: layout, crossesPx: found, lens: cam.lens, lensCreatedAt: Date(),
                                           cameraID: "test", cameraName: "test", createdAt: Date()).get()
        XCTAssertEqual(mat.quality, .good, "reprojection \(mat.reprojectionRmsPx)")
        XCTAssertEqual(mat.cameraHeightM, cam.center.z, accuracy: 0.01)
        XCTAssertEqual(mat.tiltRad, acos(cos(cam.tiltX) * cos(cam.tiltY)), accuracy: 0.003)

        // A putt along the mat: speed and start direction from two image points.
        let ab = truth[1] - truth[0]
        let base = atan2(ab.y, ab.x)
        let start = Vec2(0.30, -0.33), end = Vec2(0.30 + 0.6 * cos(base + 0.02), -0.33 + 0.6 * sin(base + 0.02))
        let ballZ: Double = Ball.radiusM
        let p0 = cam.project(start.x, start.y, ballZ), p1 = cam.project(end.x, end.y, ballZ)
        let m0 = try XCTUnwrap(mat.matPoint(fromPixel: p0, lens: cam.lens, heightM: ballZ))
        let m1 = try XCTUnwrap(mat.matPoint(fromPixel: p1, lens: cam.lens, heightM: ballZ))
        let d = m1 - m0
        XCTAssertEqual(d.length, 0.6, accuracy: 0.6 * 0.003, "distance (speed) within 0.3%")
        XCTAssertEqual(atan2(d.y, d.x), 0.02, accuracy: 0.1 * .pi / 180, "start direction within 0.1°")
    }

    func testZoomedPictureShowsAsAHeightJumpButANudgeDoesNot() throws {
        let cam = DownCamera()
        let truth = diagramCrosses()
        let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: measuredDistances(truth)).get()
        let px = truth.map { cam.project($0.x, $0.y) }
        func solve(_ pts: [Vec2]) throws -> MatCalibration {
            try MatCalibration.solve(layout: layout, crossesPx: pts, lens: cam.lens, lensCreatedAt: Date(),
                                     cameraID: "test", cameraName: "test", createdAt: Date()).get()
        }
        let before = try solve(px)
        // The arm nudged: the whole picture shifts a few pixels.
        let nudged = try solve(px.map { $0 + Vec2(6, -4) })
        XCTAssertLessThan(nudged.heightChange(from: before), 0.05)
        // The picture comes back cropped 1.4× about its center (Continuity Camera reconnecting zoomed).
        let c = Vec2(cam.cx, cam.cy)
        let zoomed = try solve(px.map { c + ($0 - c) * 1.4 })
        XCTAssertGreaterThan(zoomed.heightChange(from: before), MatCalibration.zoomSuspectFraction)
    }

    func testOutOfOrderClicksAreRejected() throws {
        let cam = DownCamera()
        let truth = diagramCrosses()
        let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: measuredDistances(truth)).get()
        var px = truth.map { cam.project($0.x, $0.y) }
        px.swapAt(1, 2)
        let r = MatCalibration.solve(layout: layout, crossesPx: px, lens: cam.lens, lensCreatedAt: Date(),
                                     cameraID: "t", cameraName: "t", createdAt: Date())
        if case .success(let m) = r { XCTAssertEqual(m.quality, .poor, "\(m.reprojectionRmsPx)") }
    }

    func testSessionCheck() throws {
        let cam = DownCamera()
        let truth = diagramCrosses()
        let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: measuredDistances(truth)).get()
        let px = truth.map { cam.project($0.x, $0.y) }
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let mat = try MatCalibration.solve(layout: layout, crossesPx: px, lens: cam.lens, lensCreatedAt: when,
                                           cameraID: "t", cameraName: "t", createdAt: when).get()
        let data = try mat.jsonData()
        XCTAssertEqual(try MatCalibration.decode(data), mat)

        guard case .unchanged = MatCheck.evaluate(mat, foundPx: px.map { $0 + Vec2(0.3, -0.2) }, lens: cam.lens, at: Date())
        else { return XCTFail() }

        var moved = cam
        moved.tiltX += 0.01
        let px2 = truth.map { moved.project($0.x, $0.y) }
        guard case .cameraMoved(let shift, let updated) = MatCheck.evaluate(mat, foundPx: px2, lens: cam.lens, at: Date())
        else { return XCTFail() }
        XCTAssertGreaterThan(shift, 5)
        XCTAssertEqual(updated.quality, .good)

        var bumped = truth
        bumped[2] = bumped[2] + Vec2(0.02, 0.01)
        let px3 = bumped.map { cam.project($0.x, $0.y) }
        guard case .crossesMoved = MatCheck.evaluate(mat, foundPx: px3, lens: cam.lens, at: Date())
        else { return XCTFail() }

        guard case .missing([3]) = MatCheck.evaluate(mat, foundPx: [px[0], px[1], px[2], nil, px[4]], lens: cam.lens, at: Date())
        else { return XCTFail() }
    }
}
