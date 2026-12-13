import Foundation

/// Plane-to-plane projective map, row-major 3×3, normalized so m[8] = 1.
/// Used to map undistorted image points onto the mat plane (TRACKING.md section 3).
public struct Homography: Equatable, Codable, Sendable {
    public var m: [Double]

    public init?(_ m: [Double]) {
        guard m.count == 9, m.allSatisfy(\.isFinite), abs(m[8]) > 1e-12 else { return nil }
        self.m = m.map { $0 / m[8] }
    }

    public static let identity = Homography([1, 0, 0, 0, 1, 0, 0, 0, 1])!

    public func apply(_ p: Vec2) -> Vec2? {
        let w = m[6] * p.x + m[7] * p.y + m[8]
        guard abs(w) > 1e-12 else { return nil }
        return Vec2((m[0] * p.x + m[1] * p.y + m[2]) / w, (m[3] * p.x + m[4] * p.y + m[5]) / w)
    }

    public var inverse: Homography? {
        let a = m
        let c00 = a[4] * a[8] - a[5] * a[7], c01 = a[5] * a[6] - a[3] * a[8], c02 = a[3] * a[7] - a[4] * a[6]
        let det = a[0] * c00 + a[1] * c01 + a[2] * c02
        guard abs(det) > 1e-15 else { return nil }
        let inv = [
            c00, a[2] * a[7] - a[1] * a[8], a[1] * a[5] - a[2] * a[4],
            c01, a[0] * a[8] - a[2] * a[6], a[2] * a[3] - a[0] * a[5],
            c02, a[1] * a[6] - a[0] * a[7], a[0] * a[4] - a[1] * a[3],
        ].map { $0 / det }
        return Homography(inv)
    }

    /// Least-squares fit mapping `from[i]` → `to[i]` (normalized DLT with h33 = 1).
    /// Needs ≥ 4 pairs, no 3 of the first 4 collinear in practice; nil if degenerate.
    public static func fit(from: [Vec2], to: [Vec2]) -> Homography? {
        guard from.count == to.count, from.count >= 4 else { return nil }
        guard let (nf, tf) = normalize(from), let (nt, tt) = normalize(to) else { return nil }
        // Normal equations A^T A h = A^T b for the 8 unknowns.
        var ata = [Double](repeating: 0, count: 64), atb = [Double](repeating: 0, count: 8)
        func add(_ row: [Double], _ b: Double) {
            for i in 0..<8 {
                atb[i] += row[i] * b
                for j in 0..<8 { ata[i * 8 + j] += row[i] * row[j] }
            }
        }
        for (p, q) in zip(nf, nt) {
            add([p.x, p.y, 1, 0, 0, 0, -q.x * p.x, -q.x * p.y], q.x)
            add([0, 0, 0, p.x, p.y, 1, -q.y * p.x, -q.y * p.y], q.y)
        }
        guard let h = solve(ata, atb, n: 8), let hn = Homography(h + [1]) else { return nil }
        // Undo the normalizations: H = T_to^-1 · Hn · T_from.
        guard let ti = tt.inverse else { return nil }
        let full = Homography(mul(mul(ti.m, hn.m), tf.m))
        guard let full else { return nil }
        // Reject a degenerate (rank-deficient) result.
        guard full.inverse != nil else { return nil }
        return full
    }

    /// RMS and worst distance between `apply(from)` and `to`.
    public func residuals(from: [Vec2], to: [Vec2]) -> (rms: Double, worst: Double) {
        var ss = 0.0, worst = 0.0
        for (p, q) in zip(from, to) {
            let d = apply(p).map { ($0 - q).length } ?? .infinity
            ss += d * d
            worst = max(worst, d)
        }
        return ((ss / Double(max(1, from.count))).squareRoot(), worst)
    }

    /// Hartley normalization: centroid to 0, mean distance √2.
    private static func normalize(_ pts: [Vec2]) -> ([Vec2], Homography)? {
        let c = pts.reduce(Vec2.zero, +) / Double(pts.count)
        let meanDist = pts.map { ($0 - c).length }.reduce(0, +) / Double(pts.count)
        guard meanDist > 1e-12 else { return nil }
        let s = 2.0.squareRoot() / meanDist
        let t = Homography([s, 0, -s * c.x, 0, s, -s * c.y, 0, 0, 1])!
        return (pts.map { ($0 - c) * s }, t)
    }

    private static func mul(_ a: [Double], _ b: [Double]) -> [Double] {
        (0..<9).map { k in
            let r = k / 3, c = k % 3
            return a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c]
        }
    }

    /// Gaussian elimination with partial pivoting. Nil if (near) singular.
    static func solve(_ a: [Double], _ b: [Double], n: Int) -> [Double]? {
        var a = a, b = b
        let scale = a.map(abs).max() ?? 0
        guard scale > 0 else { return nil }
        for col in 0..<n {
            var piv = col
            for r in (col + 1)..<n where abs(a[r * n + col]) > abs(a[piv * n + col]) { piv = r }
            guard abs(a[piv * n + col]) > 1e-12 * scale else { return nil }
            if piv != col {
                for k in 0..<n { a.swapAt(col * n + k, piv * n + k) }
                b.swapAt(col, piv)
            }
            for r in (col + 1)..<n {
                let f = a[r * n + col] / a[col * n + col]
                if f == 0 { continue }
                for k in col..<n { a[r * n + k] -= f * a[col * n + k] }
                b[r] -= f * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in (r + 1)..<n { s -= a[r * n + k] * x[k] }
            x[r] = s / a[r * n + r]
        }
        return x
    }
}
