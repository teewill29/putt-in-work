import PuttFixtures
import XCTest
@testable import PuttCore

final class LensModelTests: XCTestCase {
    // A mild phone-like lens and a strong wide lens.
    let standard = LensIntrinsics(model: .standard, width: 1920, height: 1080,
                                  K: [1400, 0, 961.3, 0, 1401, 538.7, 0, 0, 1],
                                  distortion: [0.11, -0.25, 0.0007, -0.0004, 0.12])!
    let fisheye = LensIntrinsics(model: .fisheye, width: 2704, height: 1520,
                                 K: [1180, 0, 1352, 0, 1180, 760, 0, 0, 1],
                                 distortion: [0.04, -0.012, 0.004, -0.0008])!

    func testRejectsBadShapes() {
        XCTAssertNil(LensIntrinsics(model: .standard, width: 1920, height: 1080, K: [1, 2, 3], distortion: [0, 0, 0, 0, 0]))
        XCTAssertNil(LensIntrinsics(model: .fisheye, width: 1920, height: 1080,
                                    K: [1000, 0, 960, 0, 1000, 540, 0, 0, 1], distortion: [0, 0, 0, 0, 0]))
        XCTAssertNil(LensIntrinsics(model: .standard, width: 1920, height: 1080,
                                    K: [0, 0, 960, 0, 1000, 540, 0, 0, 1], distortion: [0, 0, 0, 0, 0]))
    }

    /// Every pixel of the frame maps to a ray and back to the same pixel.
    func testPixelRoundTripAcrossFrame() throws {
        for lens in [standard, fisheye] {
            var worst = 0.0
            for v in stride(from: 0.0, through: Double(lens.height - 1), by: Double(lens.height - 1) / 20) {
                for u in stride(from: 0.0, through: Double(lens.width - 1), by: Double(lens.width - 1) / 30) {
                    let n = try XCTUnwrap(lens.normalized(fromPixel: Vec2(u, v)), "\(lens.model) \(u),\(v)")
                    worst = max(worst, (lens.pixel(fromNormalized: n) - Vec2(u, v)).length)
                }
            }
            XCTAssertLessThan(worst, 1e-6, "\(lens.model)")
        }
    }

    /// Projection agrees with the fixture renderer's independent implementation.
    func testMatchesFixtureCamera() throws {
        let cases: [(LensIntrinsics, FixtureDistortion)] = [
            (standard, .brown(k1: 0.11, k2: -0.25, p1: 0.0007, p2: -0.0004, k3: 0.12)),
            (fisheye, .fisheye(k1: 0.04, k2: -0.012, k3: 0.004, k4: -0.0008)),
        ]
        for (lens, dist) in cases {
            let cam = FixtureCamera(width: lens.width, height: lens.height, fx: lens.fx, fy: lens.fy, cx: lens.cx,
                                    cy: lens.cy, distortion: dist, rotation: .identity, position: Vec3(0, 0, 0),
                                    readoutSec: 0)
            for (x, y) in [(0.0, 0.0), (0.3, -0.2), (-0.55, 0.31), (0.62, 0.35), (-0.1, -0.38)] {
                let want = try XCTUnwrap(cam.project(Vec3(x, y, 1)))
                let got = lens.pixel(fromNormalized: Vec2(x, y))
                XCTAssertEqual(got.x, want.u, accuracy: 1e-9)
                XCTAssertEqual(got.y, want.v, accuracy: 1e-9)

                // And the inverse agrees with the fixture's ray.
                let ray = cam.ray(u: want.u, v: want.v)
                let n = try XCTUnwrap(lens.normalized(fromPixel: Vec2(want.u, want.v)))
                XCTAssertEqual(n.x, ray.x / ray.z, accuracy: 1e-9)
                XCTAssertEqual(n.y, ray.y / ray.z, accuracy: 1e-9)
            }
        }
    }

    /// Straight lines in the world are straight after undistortion: the reason we calibrate.
    func testUndistortionStraightensLines() throws {
        let cam = FixtureCamera(width: 1920, height: 1080, fx: 1400, fy: 1401, cx: 961.3, cy: 538.7,
                                distortion: .brown(k1: 0.11, k2: -0.25, p1: 0.0007, p2: -0.0004, k3: 0.12),
                                rotation: .identity, position: Vec3(0, 0, 0), readoutSec: 0)
        // A line near the top edge of the frame.
        var bent = 0.0, straight = 0.0
        var pts: [(raw: Vec2, und: Vec2)] = []
        for i in 0...20 {
            let x = -0.6 + 1.2 * Double(i) / 20
            let p = try XCTUnwrap(cam.project(Vec3(x, -0.33, 1)))
            let raw = Vec2(p.u, p.v)
            pts.append((raw, try XCTUnwrap(standard.normalized(fromPixel: raw))))
        }
        for p in pts {
            bent = max(bent, abs(p.raw.y - pts[0].raw.y))
            straight = max(straight, abs(p.und.y - (-0.33)) * standard.fy)
        }
        XCTAssertGreaterThan(bent, 1)  // this mild lens bends the line ~2 px
        XCTAssertLessThan(straight, 1e-6)
    }

    func testUnreachableFisheyePixelIsRejected() {
        // θd for θ → 90° is finite, so pixels far beyond it have no ray.
        XCTAssertNil(fisheye.normalized(fromPixel: Vec2(1352 + 1180 * 3, 760)))
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(standard)
        XCTAssertEqual(try JSONDecoder().decode(LensIntrinsics.self, from: data), standard)
        XCTAssertEqual(standard.K, [1400, 0, 961.3, 0, 1401, 538.7, 0, 0, 1])
    }
}
