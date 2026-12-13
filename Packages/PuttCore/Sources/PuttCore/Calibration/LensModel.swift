import Foundation

/// Lens models, with OpenCV's parameterizations (calibrations come from OpenCV).
public enum LensModelKind: String, Codable, Sendable {
    /// Brown–Conrady: k1, k2, p1, p2, k3.
    case standard
    /// Kannala–Brandt: k1, k2, k3, k4.
    case fisheye

    public var distortionCount: Int { self == .standard ? 5 : 4 }
}

/// Camera intrinsics for one camera + resolution. Pixel (0, 0)'s center is at u = 0, v = 0.
///
/// "Normalized" coordinates are an undistorted ray (x, y, 1) in the camera frame
/// (x right, y down, z forward).
public struct LensIntrinsics: Equatable, Codable, Sendable {
    public var model: LensModelKind
    public var width: Int
    public var height: Int
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var skew: Double
    public var distortion: [Double]

    /// `K` row-major 3×3 as OpenCV returns it. Nil when the shapes are wrong or K is degenerate.
    public init?(model: LensModelKind, width: Int, height: Int, K: [Double], distortion: [Double]) {
        guard K.count == 9, distortion.count == model.distortionCount, width > 0, height > 0,
              K[0] > 0, K[4] > 0, K.allSatisfy(\.isFinite), distortion.allSatisfy(\.isFinite) else { return nil }
        self.model = model
        self.width = width
        self.height = height
        fx = K[0]
        skew = K[1]
        cx = K[2]
        fy = K[4]
        cy = K[5]
        self.distortion = distortion
    }

    public var K: [Double] { [fx, skew, cx, 0, fy, cy, 0, 0, 1] }

    /// Undistorted normalized → distorted normalized.
    public func distort(_ p: Vec2) -> Vec2 {
        let d = distortion
        switch model {
        case .standard:
            let (k1, k2, p1, p2, k3) = (d[0], d[1], d[2], d[3], d[4])
            let r2 = p.x * p.x + p.y * p.y
            let radial = 1 + k1 * r2 + k2 * r2 * r2 + k3 * r2 * r2 * r2
            return Vec2(p.x * radial + 2 * p1 * p.x * p.y + p2 * (r2 + 2 * p.x * p.x),
                        p.y * radial + p1 * (r2 + 2 * p.y * p.y) + 2 * p2 * p.x * p.y)
        case .fisheye:
            let r = p.length
            guard r > 1e-12 else { return p }
            let theta = atan(r)
            return p * (fisheyeThetaD(theta) / r)
        }
    }

    /// Undistorted normalized → pixel.
    public func pixel(fromNormalized p: Vec2) -> Vec2 {
        let q = distort(p)
        return Vec2(fx * q.x + skew * q.y + cx, fy * q.y + cy)
    }

    /// Pixel → undistorted normalized. Nil if the inversion doesn't converge (pixel outside the
    /// region the model can describe); callers treat that as a rejected point.
    public func normalized(fromPixel px: Vec2) -> Vec2? {
        let yd = (px.y - cy) / fy
        let target = Vec2((px.x - cx - skew * yd) / fx, yd)
        let p: Vec2?
        switch model {
        case .standard: p = undistortStandard(target)
        case .fisheye: p = undistortFisheye(target)
        }
        guard let p, p.x.isFinite, p.y.isFinite else { return nil }
        // Self-check: the result must map back onto the input.
        let back = distort(p)
        guard (back - target).length < 1e-9 * max(1, target.length) else { return nil }
        return p
    }

    private func fisheyeThetaD(_ t: Double) -> Double {
        let t2 = t * t
        return t * (1 + distortion[0] * t2 + distortion[1] * t2 * t2 + distortion[2] * t2 * t2 * t2
            + distortion[3] * t2 * t2 * t2 * t2)
    }

    /// Fixed-point iteration (as OpenCV's undistortPoints, but run to convergence).
    private func undistortStandard(_ target: Vec2) -> Vec2? {
        let d = distortion
        let (k1, k2, p1, p2, k3) = (d[0], d[1], d[2], d[3], d[4])
        var p = target
        for _ in 0..<200 {
            let r2 = p.x * p.x + p.y * p.y
            let radial = 1 + k1 * r2 + k2 * r2 * r2 + k3 * r2 * r2 * r2
            guard radial > 1e-6 else { return nil }
            let dx = 2 * p1 * p.x * p.y + p2 * (r2 + 2 * p.x * p.x)
            let dy = p1 * (r2 + 2 * p.y * p.y) + 2 * p2 * p.x * p.y
            let next = Vec2((target.x - dx) / radial, (target.y - dy) / radial)
            if (next - p).length < 1e-15 { return next }
            p = next
        }
        return p
    }

    /// Radial only: solve θd(θ) = |target| for θ by 1D Newton, then r = tan θ.
    private func undistortFisheye(_ target: Vec2) -> Vec2? {
        let rd = target.length
        guard rd > 1e-12 else { return target }
        var t = min(rd, 1.5)
        for _ in 0..<100 {
            let t2 = t * t
            let f = fisheyeThetaD(t) - rd
            let df = 1 + 3 * distortion[0] * t2 + 5 * distortion[1] * t2 * t2 + 7 * distortion[2] * t2 * t2 * t2
                + 9 * distortion[3] * t2 * t2 * t2 * t2
            guard df > 1e-9 else { return nil }
            let step = f / df
            t -= step
            if abs(step) < 1e-15 { break }
        }
        guard t > 0, t < Double.pi / 2 - 1e-6 else { return nil }
        return target * (tan(t) / rd)
    }
}
