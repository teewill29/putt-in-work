import Foundation

/// One sighting of the ball: when, where in the picture, and where on the mat.
public struct BallObservation: Codable, Equatable, Sendable {
    public var timestampSec: Double
    /// Center in the full camera picture, pixels.
    public var px: Vec2
    /// Center on the mat (mat frame, meters), with the ball's height above the mat accounted for.
    public var mat: Vec2
    /// Size of the ball's blob, pixels (elongated when blurred).
    public var areaPx: Double

    public init(timestampSec: Double, px: Vec2, mat: Vec2, areaPx: Double) {
        self.timestampSec = timestampSec
        self.px = px
        self.mat = mat
        self.areaPx = areaPx
    }
}

/// Launch numbers for one putt, with how well the points fit (CLAUDE.md rule 3).
public struct ShotMeasurement: Codable, Equatable, Sendable {
    /// Ball speed at impact (leaving the face), m/s.
    public var speedMps: Double
    /// Start direction relative to the mat line (+x), radians. Positive = left.
    public var directionRad: Double
    public var impactTimeSec: Double
    /// Fitted deceleration, when there were enough points to fit one.
    public var decelMps2: Double?
    public var pointCount: Int
    /// Time covered by the points used.
    public var spanSec: Double
    /// Scatter of the points across the fitted line, meters.
    public var lineRmsM: Double
    /// Scatter along the line after the speed fit, meters.
    public var alongRmsM: Double
}

/// Everything about one detected putt: the raw points, the fit, or why it was rejected.
/// This is also what goes into a shot bundle (CLAUDE.md rule 7).
public struct ShotReport: Codable, Equatable, Sendable {
    public var address: BallObservation?
    public var points: [BallObservation]
    public var measurement: ShotMeasurement?
    /// Set when the shot can't be trusted: shown as a "re-hit" message.
    public var rejection: String?
}

/// Fits a straight roll to the ball's positions on the mat (TRACKING.md section 7).
public enum ShotFit {
    /// Deceleration assumed when there are too few points to fit one (typical mat).
    public static let nominalDecelMps2 = 0.6
    public static let minPoints = 4
    public static let minSpanSec = 0.05
    public static let maxLineRmsM = 0.003
    public static let maxAlongRmsM = 0.004

    public static func fit(points raw: [BallObservation], address: Vec2?) -> Result<ShotMeasurement, PuttError> {
        let pts = raw.sorted { $0.timestampSec < $1.timestampSec }
        guard pts.count >= minPoints else {
            return .failure(PuttError("Re-hit: the ball was only seen in \(pts.count) frame(s) after impact."))
        }
        var use = pts
        // 1. The line: total least squares through the points (and the address, which is the
        //    best-measured point: the ball sat still there for many frames). Outliers dropped.
        func tls(_ ps: [Vec2]) -> (Vec2, Vec2)? {
            guard ps.count >= 2 else { return nil }
            var m = Vec2.zero
            for p in ps { m += p }
            m = m / Double(ps.count)
            var sxx = 0.0, sxy = 0.0, syy = 0.0
            for p in ps { let d = p - m; sxx += d.x * d.x; sxy += d.x * d.y; syy += d.y * d.y }
            let th = 0.5 * atan2(2 * sxy, sxx - syy)
            return (m, Vec2(cos(th), sin(th)))
        }
        func linePoints(_ obs: [BallObservation]) -> [Vec2] { obs.map(\.mat) + (address.map { [$0] } ?? []) }
        guard var line = tls(linePoints(use)) else { return .failure(PuttError("Re-hit: couldn't fit the roll.")) }
        for _ in 0..<2 {
            let n = Vec2(-line.1.y, line.1.x)
            let res = use.map { abs(($0.mat - line.0).dot(n)) }
            let mad = res.sorted()[res.count / 2] * 1.4826
            let keep = zip(use, res).filter { $0.1 <= max(3 * mad, 0.0015) }.map(\.0)
            guard keep.count >= minPoints, keep.count < use.count, let l = tls(linePoints(keep)) else { break }
            use = keep
            line = l
        }
        var u = line.1
        if (use.last!.mat - use.first!.mat).dot(u) < 0 { u = -u }
        let n = Vec2(-u.y, u.x)
        let span = use.last!.timestampSec - use.first!.timestampSec
        guard span >= minSpanSec else { return .failure(PuttError("Re-hit: the ball was in view too briefly.")) }

        // 2. Distance along the line from the address (or the first point) against time.
        let origin = address.map { line.0 + u * ($0 - line.0).dot(u) } ?? (line.0 + u * (use.first!.mat - line.0).dot(u))
        let t0 = use.first!.timestampSec
        let ts = use.map { $0.timestampSec - t0 }
        let ss = use.map { ($0.mat - origin).dot(u) }
        let lineRms = (use.map { let e = ($0.mat - line.0).dot(n); return e * e }.reduce(0, +) / Double(use.count)).squareRoot()

        func polyfit(_ degree: Int) -> [Double]? {
            // Least squares for s = c0 + c1 t (+ c2 t²) via normal equations.
            let k = degree + 1
            var a = [Double](repeating: 0, count: k * k), b = [Double](repeating: 0, count: k)
            for (t, s) in zip(ts, ss) {
                var pw = [Double](repeating: 1, count: k)
                for i in 1..<k { pw[i] = pw[i - 1] * t }
                for i in 0..<k {
                    b[i] += pw[i] * s
                    for j in 0..<k { a[i * k + j] += pw[i] * pw[j] }
                }
            }
            return solve(a, b, k)
        }
        var coeffs: [Double]
        var decel: Double? = nil
        if use.count >= 8, span >= 0.25, let q = polyfit(2), -2 * q[2] >= 0.05, -2 * q[2] <= 3 {
            coeffs = q
            decel = -2 * q[2]
        } else {
            guard let l = polyfit(1) else { return .failure(PuttError("Re-hit: couldn't fit the speed.")) }
            coeffs = l
        }
        let alongRms = (zip(ts, ss).map { t, s -> Double in
            let fitS = coeffs[0] + coeffs[1] * t + (coeffs.count > 2 ? coeffs[2] * t * t : 0)
            return (s - fitS) * (s - fitS)
        }.reduce(0, +) / Double(ts.count)).squareRoot()

        // 3. Speed at impact: when the fitted roll was at the address.
        var tImpact = 0.0
        var speed: Double
        if let d = decel {
            let c2 = coeffs[2], c1 = coeffs[1], c0 = coeffs[0]
            if address != nil {
                let disc = c1 * c1 - 4 * c2 * c0
                tImpact = disc >= 0 ? (-c1 + disc.squareRoot()) / (2 * c2) : -c0 / c1
                // Two roots: the one just before the first point.
                if !(tImpact.isFinite) || tImpact > 0.05 || tImpact < -0.5 { tImpact = -c0 / c1 }
            }
            speed = c1 + 2 * c2 * tImpact
            _ = d
        } else {
            if address != nil { tImpact = -coeffs[0] / coeffs[1] }
            let tMean = ts.reduce(0, +) / Double(ts.count)
            speed = coeffs[1] + nominalDecelMps2 * max(0, tMean - tImpact)
        }
        guard speed > 0.05 else {
            return .failure(PuttError("Re-hit: the ball didn't move toward the target."))
        }
        guard u.x > 0 else {
            return .failure(PuttError("Re-hit: the ball rolled the wrong way along the mat."))
        }
        guard lineRms <= maxLineRmsM else {
            return .failure(PuttError(String(format: "Re-hit: the ball's track wasn't straight (%.1f mm scatter).", lineRms * 1000)))
        }
        guard alongRms <= maxAlongRmsM else {
            return .failure(PuttError(String(format: "Re-hit: the ball's timing was uneven (%.1f mm scatter).", alongRms * 1000)))
        }
        return .success(ShotMeasurement(speedMps: speed, directionRad: atan2(u.y, u.x), impactTimeSec: t0 + tImpact,
                                        decelMps2: decel, pointCount: use.count, spanSec: span,
                                        lineRmsM: lineRms, alongRmsM: alongRms))
    }

    /// Small dense solve (Gaussian elimination with partial pivoting).
    static func solve(_ a0: [Double], _ b0: [Double], _ n: Int) -> [Double]? {
        var a = a0, b = b0
        for c in 0..<n {
            var p = c
            for r in c + 1..<n where abs(a[r * n + c]) > abs(a[p * n + c]) { p = r }
            guard abs(a[p * n + c]) > 1e-15 else { return nil }
            if p != c {
                for k in 0..<n { a.swapAt(c * n + k, p * n + k) }
                b.swapAt(c, p)
            }
            for r in c + 1..<n {
                let f = a[r * n + c] / a[c * n + c]
                for k in c..<n { a[r * n + k] -= f * a[c * n + k] }
                b[r] -= f * b[c]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in r + 1..<n { s -= a[r * n + k] * x[k] }
            x[r] = s / a[r * n + r]
        }
        return x
    }
}
