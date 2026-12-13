import PuttFixtures
import XCTest
@testable import PuttCore

/// Pose from the mat homography, checked against the independent fixture camera.
final class PlanePoseTests: XCTestCase {
    let dist = FixtureDistortion.brown(k1: 0.11, k2: -0.25, p1: 0.0007, p2: -0.0004, k3: 0.12)
    let lens = LensIntrinsics(model: .standard, width: 1920, height: 1080, K: [1400, 0, 961.3, 0, 1401, 538.7, 0, 0, 1],
                              distortion: [0.11, -0.25, 0.0007, -0.0004, 0.12])!

    func camera(tiltX: Double = 0.03, tiltY: Double = -0.02, yaw: Double = 0.01) -> FixtureCamera {
        FixtureCamera(width: 1920, height: 1080, fx: 1400, fy: 1401, cx: 961.3, cy: 538.7, distortion: dist,
                      rotation: FixtureCamera.overheadRotation(tiltXRad: tiltX, tiltYRad: tiltY, yawRad: yaw),
                      position: Vec3(0.25, -0.03, 1.07), readoutSec: 0)
    }

    /// Mat points (e.g. marker corners) → pixels → undistorted → homography → pose.
    func pose(_ cam: FixtureCamera) throws -> PlanePose {
        var mat: [Vec2] = [], img: [Vec2] = []
        for x in stride(from: -0.2, through: 0.7, by: 0.15) {
            for y in stride(from: -0.3, through: 0.25, by: 0.11) {
                let px = try XCTUnwrap(cam.project(Vec3(x, y, 0)))
                mat.append(Vec2(x, y))
                img.append(try XCTUnwrap(lens.normalized(fromPixel: Vec2(px.u, px.v))))
            }
        }
        let h = try XCTUnwrap(Homography.fit(from: mat, to: img))
        return try XCTUnwrap(PlanePose(matToNormalized: h))
    }

    func testRecoversCameraPosition() throws {
        for (tx, ty, yaw) in [(0.0, 0.0, 0.0), (0.03, -0.02, 0.01), (-0.08, 0.05, 0.4)] {
            let cam = camera(tiltX: tx, tiltY: ty, yaw: yaw)
            let c = try pose(cam).cameraPosition
            XCTAssertEqual(c.x, 0.25, accuracy: 1e-6)
            XCTAssertEqual(c.y, -0.03, accuracy: 1e-6)
            XCTAssertEqual(c.z, 1.07, accuracy: 1e-6)
        }
    }

    /// The ball's image center sits over a point one radius above the mat. Treating it as on
    /// the mat would misplace it; intersecting at the right height doesn't.
    func testBallCenterParallax() throws {
        let cam = camera()
        let p = try pose(cam)
        let ball = Vec3(0.55, 0.18, Ball.radiusM)  // far from under the camera: parallax is large
        let px = try XCTUnwrap(cam.project(ball))
        let n = try XCTUnwrap(lens.normalized(fromPixel: Vec2(px.u, px.v)))
        let right = try XCTUnwrap(p.intersect(normalized: n, heightM: Ball.radiusM))
        XCTAssertEqual(right.x, ball.x, accuracy: 1e-6)
        XCTAssertEqual(right.y, ball.y, accuracy: 1e-6)
        let naive = try XCTUnwrap(p.intersect(normalized: n, heightM: 0))
        XCTAssertGreaterThan((naive - Vec2(ball.x, ball.y)).length, 0.005)  // > 5 mm error if ignored
    }

    func testProjectMatchesHomography() throws {
        let cam = camera()
        let p = try pose(cam)
        let w = Vector3(0.1, -0.12, 0.05)
        let px = try XCTUnwrap(cam.project(Vec3(w.x, w.y, w.z)))
        let n = try XCTUnwrap(lens.normalized(fromPixel: Vec2(px.u, px.v)))
        let got = try XCTUnwrap(p.project(w))
        XCTAssertLessThan((got - n).length, 1e-8)
    }

    func testRejectsBehindCamera() throws {
        let p = try pose(camera())
        // A ray pointing up from the mat plane at a height above the camera never hits.
        XCTAssertNil(p.intersect(normalized: Vec2(0, 0), heightM: 2.0))
    }
}
