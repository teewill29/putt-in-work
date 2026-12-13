import Foundation

/// Lens distortion models, matching OpenCV's parameterizations so real calibrations can be
/// plugged in.
public enum FixtureDistortion: Equatable, Codable, Sendable {
    case none
    /// OpenCV standard model: k1, k2, p1, p2, k3.
    case brown(k1: Double, k2: Double, p1: Double, p2: Double, k3: Double)
    /// OpenCV fisheye (Kannala–Brandt): k1…k4.
    case fisheye(k1: Double, k2: Double, k3: Double, k4: Double)

    /// Undistorted normalized coords → distorted normalized coords.
    func distort(_ x: Double, _ y: Double) -> (Double, Double) {
        switch self {
        case .none:
            return (x, y)
        case let .brown(k1, k2, p1, p2, k3):
            let r2 = x * x + y * y
            let radial = 1 + r2 * (k1 + r2 * (k2 + r2 * k3))
            return (x * radial + 2 * p1 * x * y + p2 * (r2 + 2 * x * x),
                    y * radial + p1 * (r2 + 2 * y * y) + 2 * p2 * x * y)
        case let .fisheye(k1, k2, k3, k4):
            let r = (x * x + y * y).squareRoot()
            if r < 1e-12 { return (x, y) }
            let th = atan(r)
            let t2 = th * th
            let thd = th * (1 + t2 * (k1 + t2 * (k2 + t2 * (k3 + t2 * k4))))
            let s = thd / r
            return (x * s, y * s)
        }
    }

    /// Inverse of `distort` by 2D Newton iteration with a numerical Jacobian.
    /// (The tracker uses a different method, so the two implementations check each other.)
    func undistort(_ xd: Double, _ yd: Double) -> (Double, Double) {
        if case .none = self { return (xd, yd) }
        var x = xd, y = yd
        let h = 1e-7
        for _ in 0..<50 {
            let (fx, fy) = distort(x, y)
            let ex = fx - xd, ey = fy - yd
            if ex * ex + ey * ey < 1e-26 { break }
            let (ax, ay) = distort(x + h, y)
            let (bx, by) = distort(x, y + h)
            let j00 = (ax - fx) / h, j10 = (ay - fy) / h
            let j01 = (bx - fx) / h, j11 = (by - fy) / h
            let det = j00 * j11 - j01 * j10
            if abs(det) < 1e-15 { break }
            x -= (j11 * ex - j01 * ey) / det
            y -= (-j10 * ex + j00 * ey) / det
        }
        return (x, y)
    }
}

/// Pinhole camera with distortion and a pose above the mat.
///
/// World (mat) frame: origin at the ball's address spot, z up, x along the target line toward
/// the target, y to the left of the target line (right-handed). Camera frame follows OpenCV:
/// x right, y down, z forward. `rotation` maps world → camera: `Xc = R · (Xw − position)`.
public struct FixtureCamera: Equatable, Codable, Sendable {
    public var width: Int
    public var height: Int
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var distortion: FixtureDistortion
    public var rotation: Mat3
    public var position: Vec3
    /// Rolling-shutter readout: row `r` starts exposing at `t_frame + (r / height) · readoutSec`.
    public var readoutSec: Double

    public init(width: Int, height: Int, fx: Double, fy: Double, cx: Double, cy: Double,
                distortion: FixtureDistortion, rotation: Mat3, position: Vec3, readoutSec: Double) {
        self.width = width
        self.height = height
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.distortion = distortion
        self.rotation = rotation
        self.position = position
        self.readoutSec = readoutSec
    }

    /// Looking straight down with image x along world x (target line along image rows), then
    /// tilted by small angles (radians) about the camera's own axes.
    public static func overheadRotation(tiltXRad: Double = 0, tiltYRad: Double = 0, yawRad: Double = 0) -> Mat3 {
        let down = Mat3(rows: [1, 0, 0, 0, -1, 0, 0, 0, -1])
        return Mat3.rotX(tiltXRad) * Mat3.rotY(tiltYRad) * Mat3.rotZ(yawRad) * down
    }

    /// World point → pixel (u right, v down; pixel centers at integer + 0.5 is NOT assumed:
    /// pixel (0,0) center is at u = 0, v = 0, as in OpenCV).
    public func project(_ p: Vec3) -> (u: Double, v: Double)? {
        let c = rotation.apply(p - position)
        guard c.z > 1e-9 else { return nil }
        let (xd, yd) = distortion.distort(c.x / c.z, c.y / c.z)
        return (fx * xd + cx, fy * yd + cy)
    }

    /// Unit ray direction in world coordinates through pixel (u, v).
    public func ray(u: Double, v: Double) -> Vec3 {
        let (x, y) = distortion.undistort((u - cx) / fx, (v - cy) / fy)
        return rotation.transposed.apply(Vec3(x, y, 1)).normalized
    }
}
