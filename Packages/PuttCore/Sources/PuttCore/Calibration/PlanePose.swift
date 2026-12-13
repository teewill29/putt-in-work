import Foundation

/// 3D vector (meters). Named `Vector3` so it never clashes with the fixture renderer's types.
public struct Vector3: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var normalized: Vector3 { let l = length; return l > 0 ? self / l : self }
    public func dot(_ o: Vector3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vector3) -> Vector3 { Vector3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }

    public static func + (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vector3, s: Double) -> Vector3 { Vector3(a.x * s, a.y * s, a.z * s) }
    public static func / (a: Vector3, s: Double) -> Vector3 { Vector3(a.x / s, a.y / s, a.z / s) }
}

/// Camera pose relative to the mat plane, from the homography mat (x, y meters, z = 0) →
/// undistorted normalized image coordinates.
///
/// Mat frame: x toward the target, y to the left, z up (right-handed). Camera frame: OpenCV
/// (x right, y down, z forward). `rotation` columns are the mat axes in camera coordinates:
/// `Xc = R · Xw + t`.
public struct PlanePose: Equatable, Codable, Sendable {
    /// Row-major 3×3.
    public var rotation: [Double]
    public var translation: Vector3

    /// Nil if the homography doesn't describe a plane in front of the camera.
    public init?(matToNormalized h: Homography) {
        let m = h.m
        var h1 = Vector3(m[0], m[3], m[6]), h2 = Vector3(m[1], m[4], m[7]), h3 = Vector3(m[2], m[5], m[8])
        let n1 = h1.length, n2 = h2.length
        guard n1 > 1e-12, n2 > 1e-12 else { return nil }
        var lambda = 2 / (n1 + n2)
        // The plane must be in front of the camera.
        if h3.z * lambda < 0 { lambda = -lambda }
        h1 = h1 * lambda
        h2 = h2 * lambda
        h3 = h3 * lambda
        // Nearest rotation to [h1 h2 h1×h2]: orthonormalize symmetrically around the bisector.
        let a = h1.normalized, b = h2.normalized
        let z = a.cross(b).normalized
        let mid = (a + b).normalized, perp = z.cross(mid).normalized
        let r1 = (mid - perp).normalized, r2 = (mid + perp).normalized
        guard r1.length > 0.5, r2.length > 0.5, z.length > 0.5 else { return nil }
        rotation = [r1.x, r2.x, z.x, r1.y, r2.y, z.y, r1.z, r2.z, z.z]
        translation = h3
    }

    /// Camera center in mat coordinates (z = height above the mat).
    public var cameraPosition: Vector3 {
        let r = rotation, t = translation
        // C = -Rᵀ t
        return Vector3(-(r[0] * t.x + r[3] * t.y + r[6] * t.z),
                       -(r[1] * t.x + r[4] * t.y + r[7] * t.z),
                       -(r[2] * t.x + r[5] * t.y + r[8] * t.z))
    }

    /// Where the ray through an undistorted normalized image point meets the horizontal plane
    /// at `heightM` above the mat. For the ball, the visible center is the sphere's center, at
    /// one radius above the mat (TRACKING.md section 3, parallax).
    public func intersect(normalized p: Vec2, heightM: Double) -> Vec2? {
        let r = rotation
        let d = Vector3(r[0] * p.x + r[3] * p.y + r[6], r[1] * p.x + r[4] * p.y + r[7], r[2] * p.x + r[5] * p.y + r[8])
        let c = cameraPosition
        guard abs(d.z) > 1e-12 else { return nil }
        let s = (heightM - c.z) / d.z
        guard s > 0 else { return nil }
        return Vec2(c.x + s * d.x, c.y + s * d.y)
    }

    /// Projects a mat-frame point to normalized image coordinates.
    public func project(_ w: Vector3) -> Vec2? {
        let r = rotation, t = translation
        let c = Vector3(r[0] * w.x + r[1] * w.y + r[2] * w.z + t.x,
                        r[3] * w.x + r[4] * w.y + r[5] * w.z + t.y,
                        r[6] * w.x + r[7] * w.y + r[8] * w.z + t.z)
        guard c.z > 1e-9 else { return nil }
        return Vec2(c.x / c.z, c.y / c.z)
    }
}
