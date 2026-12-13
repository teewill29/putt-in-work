import XCTest
@testable import PuttFixtures

final class FixtureLensTests: XCTestCase {
    /// ray() and project() are inverses everywhere on the sensor, for every lens model.
    func testRayProjectRoundTrip() {
        for preset in FixtureCameraPreset.allCases {
            let cam = preset.camera()
            var worst = 0.0
            for i in 0...10 {
                for j in 0...10 {
                    let u = Double(cam.width - 1) * Double(i) / 10
                    let v = Double(cam.height - 1) * Double(j) / 10
                    let p = cam.position + cam.ray(u: u, v: v) * 1.3
                    guard let q = cam.project(p) else { return XCTFail("\(preset) (\(u),\(v)) behind camera") }
                    worst = max(worst, hypot(q.u - u, q.v - v))
                }
            }
            XCTAssertLessThan(worst, 1e-6, "\(preset)")
        }
    }

    func testCameraLooksDownWithTargetLineAlongRows() {
        let cam = FixtureCameraPreset.goPro27K60Linear.camera(tiltXRad: 0, tiltYRad: 0, yawRad: 0)
        let a = cam.project(Vec3(0, 0, 0))!, b = cam.project(Vec3(0.5, 0, 0))!
        // +x on the mat goes right in the image, nearly no vertical change.
        XCTAssertGreaterThan(b.u - a.u, 600)
        XCTAssertLessThan(abs(b.v - a.v), 1)
        // +y (left of target) goes up in the image.
        let c = cam.project(Vec3(0, 0.2, 0))!
        XCTAssertLessThan(c.v, a.v - 200)
    }
}

final class FixtureRendererTests: XCTestCase {
    /// Centroid (sensor coords) and count of pixels brighter than `threshold`.
    func bright(_ f: LumaFrame, above threshold: UInt8) -> (u: Double, v: Double, count: Int, du: Double, dv: Double) {
        var su = 0.0, sv = 0.0, n = 0
        var minU = Int.max, maxU = Int.min, minV = Int.max, maxV = Int.min
        for j in 0..<f.height {
            for i in 0..<f.width where f[i, j] > threshold {
                su += Double(i + f.originX)
                sv += Double(j + f.originY)
                n += 1
                minU = min(minU, i); maxU = max(maxU, i); minV = min(minV, j); maxV = max(maxV, j)
            }
        }
        guard n > 0 else { return (0, 0, 0, 0, 0) }
        return (su / Double(n), sv / Double(n), n, Double(maxU - minU + 1), Double(maxV - minV + 1))
    }

    func cleanSpec(speed: Double = 2.0, directionRad: Double = 0, putter: Bool = false) -> FixtureSpec {
        var s = FixtureSpec.putt(preset: .goPro27K60Linear, speedMps: speed, directionRad: directionRad, withPutter: putter)
        s.noiseSigma = 0
        return s
    }

    func testBallAtRestIsWhereAndAsBigAsExpected() {
        let spec = cleanSpec()
        let r = FixtureRenderer(spec: spec)
        let f = r.render(index: 0, timestampSec: 0.05)  // before impact
        let b = bright(f, above: UInt8(spec.carpetLuma + 30))
        let c = spec.camera.project(Vec3(0, 0, FixtureConstants.ballRadiusM))!
        XCTAssertEqual(b.u, c.u, accuracy: 0.5)
        XCTAssertEqual(b.v, c.v, accuracy: 0.5)
        let expectedDiameterPx = 2 * FixtureConstants.ballRadiusM * spec.camera.fx / (spec.camera.position.z - FixtureConstants.ballRadiusM)
        let measuredDiameterPx = 2 * (Double(b.count) / .pi).squareRoot()
        XCTAssertEqual(measuredDiameterPx, expectedDiameterPx, accuracy: expectedDiameterPx * 0.05)
    }

    func testDeterministicPerSeed() {
        var spec = FixtureSpec.putt(preset: .webcam1080p30, speedMps: 1.5, directionRad: 0.01)
        let a = FixtureRenderer(spec: spec).render(index: 3, timestampSec: 0.25)
        let b = FixtureRenderer(spec: spec).render(index: 3, timestampSec: 0.25)
        XCTAssertEqual(a.pixels, b.pixels)
        spec.seed = 2
        let c = FixtureRenderer(spec: spec).render(index: 3, timestampSec: 0.25)
        XCTAssertNotEqual(a.pixels, c.pixels)
    }

    func testDroppedFramesAndTimestamps() {
        var spec = cleanSpec()
        spec.droppedFrames = [4, 9]
        spec.frameCount = 12
        let r = FixtureRenderer(spec: spec)
        let truth = r.truth()
        XCTAssertEqual(truth.frames.map(\.index), [0, 1, 2, 3, 5, 6, 7, 8, 10, 11])
        for (a, b) in zip(truth.frames, truth.frames.dropFirst()) {
            XCTAssertEqual(b.timestampSec - a.timestampSec, Double(b.index - a.index) / spec.fps, accuracy: 1e-12)
        }
        XCTAssertEqual(truth.startDirectionRightRad, -spec.ball.directionRad)
    }

    func testJitterIsBounded() {
        var spec = cleanSpec()
        spec.timestampJitterSec = 0.0005
        let ts = FixtureRenderer(spec: spec).timestamps()
        for (i, t) in ts.enumerated() {
            XCTAssertEqual(t, Double(i) / spec.fps, accuracy: 0.0005 * 6)
        }
    }

    func testMotionBlurStretchesAlongTravel() {
        var spec = cleanSpec(speed: 3.0)
        spec.exposureSec = 1.0 / 120
        spec.temporalSamples = 24
        spec.camera.readoutSec = 0
        let r = FixtureRenderer(spec: spec)
        let still = bright(r.render(index: 0, timestampSec: 0.1), above: UInt8(spec.carpetLuma + 30))
        let moving = bright(r.render(index: 0, timestampSec: 0.3), above: UInt8(spec.carpetLuma + 30))
        // ~2.94 m/s × 1/120 s ≈ 24.5 mm ≈ 37 px of travel. A blurred disk's profile along the
        // travel is a trapezoid, so a brightness threshold at fraction f of the peak sees a
        // stretch of about (1 − 2f) × travel: between a quarter and all of it here.
        let travelPx = spec.ball.speed(at: 0.3) * spec.exposureSec * spec.camera.fx / (spec.camera.position.z - FixtureConstants.ballRadiusM)
        XCTAssertGreaterThan(moving.du - still.du, 0.25 * travelPx)
        XCTAssertLessThan(moving.du - still.du, travelPx)
        XCTAssertEqual(moving.dv, still.dv, accuracy: 3)
        // TRACKING.md §6: the blurred blob's centroid is the ball at mid-exposure.
        let mid = spec.camera.project(spec.ball.center(at: 0.3 + spec.exposureSec / 2))!
        XCTAssertEqual(moving.u, mid.u, accuracy: 0.5)
        XCTAssertEqual(moving.v, mid.v, accuracy: 0.5)
    }

    /// With a rolling shutter, a ball moving down the image is caught later (further along)
    /// on lower rows: its centroid shifts by about speed × readout × (row / height).
    func testRollingShutterShift() {
        var spec = cleanSpec(speed: 2.0, directionRad: -.pi / 2)  // toward −y = down the image
        spec.exposureSec = 1.0 / 2000
        spec.temporalSamples = 4
        spec.camera.readoutSec = 0
        let t = 0.3
        let still = bright(FixtureRenderer(spec: spec).render(index: 0, timestampSec: t), above: 120)
        spec.camera.readoutSec = 0.02
        let rolling = bright(FixtureRenderer(spec: spec).render(index: 0, timestampSec: t), above: 120)

        let rowFraction = (still.v + 0.5) / Double(spec.camera.height)
        let speedPxPerSec = spec.ball.speed(at: t) * spec.camera.fx / (spec.camera.position.z - FixtureConstants.ballRadiusM)
        let expected = speedPxPerSec * 0.02 * rowFraction
        XCTAssertGreaterThan(expected, 20)
        XCTAssertEqual(rolling.v - still.v, expected, accuracy: expected * 0.1)
        XCTAssertEqual(rolling.u, still.u, accuracy: 0.5)
    }

    func testPutterHeadAndAlignmentLine() {
        let spec = cleanSpec(putter: true)
        let p = spec.putter!
        let f = FixtureRenderer(spec: spec).render(index: 0, timestampSec: p.impactTimeSec - 0.05)
        let face = p.faceX(at: p.impactTimeSec - 0.05)
        func luma(_ x: Double, _ y: Double) -> Double {
            let q = spec.camera.project(Vec3(x, y, p.topHeightM))!
            return Double(f[Int(q.u.rounded()) - f.originX, Int(q.v.rounded()) - f.originY])
        }
        XCTAssertEqual(luma(face - 0.015, 0.03), p.luma, accuracy: 3)
        XCTAssertEqual(luma(face - 0.015, 0), p.alignmentLineLuma, accuracy: 60)  // 2 mm line ≈ 3 px, partly blended
    }

    func testCropCoversTrackingZone() {
        let spec = FixtureSpec.putt(preset: .goPro27K60Wide, speedMps: 2, directionRad: 0)
        let crop = spec.crop!
        for (x, y) in [(-0.15, -0.25), (0.75, 0.25), (0.0, 0.0)] {
            let q = spec.camera.project(Vec3(x, y, 0))!
            XCTAssertGreaterThanOrEqual(q.u, Double(crop.x) - 1)
            XCTAssertLessThanOrEqual(q.u, Double(crop.x + crop.width) + 1)
            XCTAssertGreaterThanOrEqual(q.v, Double(crop.y) - 1)
            XCTAssertLessThanOrEqual(q.v, Double(crop.y + crop.height) + 1)
        }
    }
}
