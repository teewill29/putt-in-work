import Foundation

/// A regular grid of heights (meters) over the green plane, sampled with Catmull-Rom bicubic
/// interpolation so the slope is smooth across cells (PHYSICS.md section 2: bilinear gives a
/// kinked gradient, seen as wobbly break). Catmull-Rom reproduces planes exactly, so a uniform
/// slope reads exactly.
public struct HeightGrid: Equatable, Sendable {
    /// Green-frame position of sample (col 0, row 0).
    public var origin: Vec2
    public var cellSizeM: Double
    public var cols: Int
    public var rows: Int
    /// Row-major: index = row · cols + col; row runs along +y, col along +x.
    public var heightsM: [Float]

    public init(origin: Vec2, cellSizeM: Double, cols: Int, rows: Int, heightsM: [Float]) {
        precondition(cols >= 2 && rows >= 2 && cellSizeM > 0 && heightsM.count == cols * rows)
        self.origin = origin
        self.cellSizeM = cellSizeM
        self.cols = cols
        self.rows = rows
        self.heightsM = heightsM
    }

    /// Samples `h(p)` on a grid covering `min`…`max`.
    public init(min: Vec2, max: Vec2, cellSizeM: Double, height: (Vec2) -> Double) {
        let c = Int(((max.x - min.x) / cellSizeM).rounded(.up)) + 1
        let r = Int(((max.y - min.y) / cellSizeM).rounded(.up)) + 1
        var hs = [Float](repeating: 0, count: c * r)
        for j in 0..<r {
            for i in 0..<c {
                hs[j * c + i] = Float(height(Vec2(min.x + Double(i) * cellSizeM, min.y + Double(j) * cellSizeM)))
            }
        }
        self.init(origin: min, cellSizeM: cellSizeM, cols: c, rows: r, heightsM: hs)
    }

    public var maxCorner: Vec2 { origin + Vec2(Double(cols - 1) * cellSizeM, Double(rows - 1) * cellSizeM) }

    private func raw(_ i: Int, _ j: Int) -> Double { Double(heightsM[j * cols + i]) }

    /// Height of node (i, j), extrapolated linearly past the edges (keeps the edge slope instead
    /// of flattening it; planes stay exact).
    private func at(_ i: Int, _ j: Int) -> Double {
        func alongX(_ j: Int) -> Double {
            if i < 0 { return raw(0, j) + Double(i) * (raw(1, j) - raw(0, j)) }
            if i > cols - 1 { return raw(cols - 1, j) + Double(i - cols + 1) * (raw(cols - 1, j) - raw(cols - 2, j)) }
            return raw(i, j)
        }
        if j < 0 { return alongX(0) + Double(j) * (alongX(1) - alongX(0)) }
        if j > rows - 1 { return alongX(rows - 1) + Double(j - rows + 1) * (alongX(rows - 1) - alongX(rows - 2)) }
        return alongX(j)
    }

    /// Catmull-Rom weights and their derivatives for fraction `t`.
    private static func weights(_ t: Double) -> (w: (Double, Double, Double, Double), d: (Double, Double, Double, Double)) {
        let t2 = t * t, t3 = t2 * t
        let w = (0.5 * (-t3 + 2 * t2 - t), 0.5 * (3 * t3 - 5 * t2 + 2), 0.5 * (-3 * t3 + 4 * t2 + t), 0.5 * (t3 - t2))
        let d = (0.5 * (-3 * t2 + 4 * t - 1), 0.5 * (9 * t2 - 10 * t), 0.5 * (-9 * t2 + 8 * t + 1), 0.5 * (3 * t2 - 2 * t))
        return (w, d)
    }

    private func cell(_ p: Vec2) -> (i: Int, j: Int, fx: Double, fy: Double) {
        // Clamped before Int(): a non-finite or huge coordinate traps the conversion.
        func safe(_ v: Double) -> Double { v.isFinite ? Swift.min(Swift.max(v, -1e6), 1e6) : 0 }
        let gx = safe((p.x - origin.x) / cellSizeM), gy = safe((p.y - origin.y) / cellSizeM)
        let i = Swift.min(Swift.max(Int(floor(gx)), 0), cols - 2)
        let j = Swift.min(Swift.max(Int(floor(gy)), 0), rows - 2)
        return (i, j, gx - Double(i), gy - Double(j))
    }

    /// Height and gradient (∂h/∂x, ∂h/∂y) at `p`.
    public func sample(_ p: Vec2) -> (height: Double, gradient: Vec2) {
        let c = cell(p)
        let (wx, dx) = Self.weights(c.fx)
        let (wy, dy) = Self.weights(c.fy)
        let wxs = [wx.0, wx.1, wx.2, wx.3], dxs = [dx.0, dx.1, dx.2, dx.3]
        let wys = [wy.0, wy.1, wy.2, wy.3], dys = [dy.0, dy.1, dy.2, dy.3]
        var h = 0.0, hx = 0.0, hy = 0.0
        for b in 0..<4 {
            var row = 0.0, rowD = 0.0
            for a in 0..<4 {
                let v = at(c.i - 1 + a, c.j - 1 + b)
                row += wxs[a] * v
                rowD += dxs[a] * v
            }
            h += wys[b] * row
            hx += wys[b] * rowD
            hy += dys[b] * row
        }
        return (h, Vec2(hx / cellSizeM, hy / cellSizeM))
    }

    public func height(at p: Vec2) -> Double { sample(p).height }
    public func gradient(at p: Vec2) -> Vec2 { sample(p).gradient }
}
