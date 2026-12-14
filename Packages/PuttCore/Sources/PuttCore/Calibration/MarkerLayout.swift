import Foundation

/// One tape-measured distance between two mat markers (indices into the marker list).
public struct MeasuredDistance: Codable, Equatable, Sendable {
    public var a: Int
    public var b: Int
    public var meters: Double

    public init(a: Int, b: Int, meters: Double) {
        self.a = a
        self.b = b
        self.meters = meters
    }
}

/// Marker positions on the mat solved from measured distances. Marker 0 is the origin and
/// marker 1 lies on +x. The sign of y is arbitrary here: `MatCalibration` picks it so the
/// camera ends up above the mat.
public struct MarkerLayout: Codable, Equatable, Sendable {
    public var positions: [Vec2]
    public var distances: [MeasuredDistance]
    /// Fitted minus measured, per distance (meters).
    public var residualsM: [Double]
    public var rmsM: Double
    public var worstM: Double
    /// For each distance: measured minus what the other distances imply (meters). Far more
    /// sensitive to one bad reading than the least-squares residuals, which spread it around.
    public var crossCheckM: [Double]
    /// `crossCheckM` in units of its expected spread for honest readings (which depends on the
    /// geometry: nearly collinear markers pin some distances down poorly).
    public var crossCheckSigma: [Double] = []
    /// When the distances disagree: the one whose removal makes the rest agree, and how far
    /// its measurement is from what the others imply (measured − implied, meters).
    public var suspect: Int?
    public var suspectErrorM: Double?

    public var worstCrossCheckM: Double { crossCheckM.map(abs).max() ?? 0 }
    public var worstCrossCheckSigma: Double { crossCheckSigma.map(abs).max() ?? 0 }

    /// The distances agree within tape-measure accuracy.
    public var isConsistent: Bool { worstCrossCheckSigma <= MarkerLayoutSolver.maxSigma }

    /// The crossings of a putting mat's two printed parallel lines with its printed tick marks,
    /// taken as an exact rectangle grid: the tick marks are printed square across both lines,
    /// so one measured line spacing and one set of tick positions place every crossing.
    /// Measuring each line's ticks separately would let tape slop skew the grid: 1/32 in each
    /// way over lines 2 in apart turns the reference by about 1.8°.
    /// Order: line 1's crossings, then line 2's, each in tick order. Marker 0 (first tick, line 1)
    /// is the origin and marker 1 (second tick, line 1) lies on +x, along the lines.
    public static func printedMat(lineSpacingM: Double, tickPositionsM: [Double]) -> Result<MarkerLayout, PuttError> {
        guard tickPositionsM.count >= 2 else { return .failure(PuttError("Need at least 2 tick marks in view.")) }
        guard lineSpacingM > 0.01 else { return .failure(PuttError("Line spacing must be more than 1 cm.")) }
        let x = tickPositionsM.map { $0 - tickPositionsM[0] }
        for i in 1..<x.count where x[i] - x[i - 1] < 0.05 {
            return .failure(PuttError("Tick marks must be in order and at least 5 cm apart."))
        }
        let positions = x.map { Vec2($0, 0) } + x.map { Vec2($0, lineSpacingM) }
        return .success(MarkerLayout(positions: positions, distances: [], residualsM: [], rmsM: 0, worstM: 0,
                                     crossCheckM: []))
    }

    public func mirrored() -> MarkerLayout {
        var m = self
        m.positions = positions.map { Vec2($0.x, -$0.y) }
        return m
    }
}

/// Least-squares 2-D layout from pairwise distances (trilateration start, then Gauss–Newton).
public enum MarkerLayoutSolver {
    /// Assumed spread of one honest tape reading: 1/32 in.
    public static let readingSigmaM = 0.0254 / 32
    /// A reading this many spreads from what the others imply is flagged.
    public static let maxSigma = 4.0

    /// Every pair of `markerCount` markers must be measured exactly once.
    public static func solve(markerCount n: Int, distances: [MeasuredDistance]) -> Result<MarkerLayout, PuttError> {
        guard n >= 4 else { return .failure(PuttError("Need at least 4 markers.")) }
        var table = [Double?](repeating: nil, count: n * n)
        for d in distances {
            guard d.a != d.b, (0..<n).contains(d.a), (0..<n).contains(d.b) else {
                return .failure(PuttError("A distance names a marker that doesn't exist."))
            }
            guard d.meters.isFinite, d.meters > 0.01 else {
                return .failure(PuttError("Every distance must be a positive length."))
            }
            guard table[d.a * n + d.b] == nil else { return .failure(PuttError("A pair was measured twice.")) }
            table[d.a * n + d.b] = d.meters
            table[d.b * n + d.a] = d.meters
        }
        guard distances.count == n * (n - 1) / 2 else {
            return .failure(PuttError("Measure every pair: \(n * (n - 1) / 2) distances."))
        }
        func dist(_ i: Int, _ j: Int) -> Double { table[i * n + j]! }

        // Trilateration start: 0 at the origin, 1 on +x, the rest from their distances to 0 and 1.
        let d01 = dist(0, 1)
        var p = [Vec2](repeating: .zero, count: n)
        p[1] = Vec2(d01, 0)
        for k in 2..<n {
            let x = (dist(0, k) * dist(0, k) - dist(1, k) * dist(1, k) + d01 * d01) / (2 * d01)
            let y = max(0, dist(0, k) * dist(0, k) - x * x).squareRoot()
            // Choose the side that best fits the markers already placed.
            var best = Vec2(x, y), bestErr = Double.infinity
            for cand in [Vec2(x, y), Vec2(x, -y)] {
                var e = 0.0
                for j in 2..<k { let r = (cand - p[j]).length - dist(j, k); e += r * r }
                if e < bestErr { bestErr = e; best = cand }
            }
            p[k] = best
        }
        guard let fitted = refine(p, distances: distances) else {
            return .failure(PuttError("These distances can't be laid out flat. Check each one."))
        }
        var layout = summarize(fitted, distances: distances)
        // Leave each distance out in turn: compare it with what the rest imply. The one whose
        // removal fits the rest best is the likely mis-measurement.
        layout.crossCheckSigma = distances.map { _ in 0 }
        for k in distances.indices {
            var rest = distances
            rest.remove(at: k)
            let d = distances[k]
            guard let q = refine(fitted, distances: rest) else {
                layout.crossCheckM[k] = .infinity
                layout.crossCheckSigma[k] = .infinity
                continue
            }
            let implied = (q[d.a] - q[d.b]).length
            layout.crossCheckM[k] = d.meters - implied
            // Spread of the implied distance: how much it moves per unit change of each other reading.
            var gain2 = 0.0
            let h = 1e-5
            for j in rest.indices {
                var bumped = rest
                bumped[j].meters += h
                guard let qb = refine(q, distances: bumped) else { continue }
                let g = ((qb[d.a] - qb[d.b]).length - implied) / h
                gain2 += g * g
            }
            let spread = readingSigmaM * (1 + gain2).squareRoot()
            layout.crossCheckSigma[k] = layout.crossCheckM[k] / spread
        }
        if !layout.isConsistent, let k = distances.indices.max(by: { abs(layout.crossCheckSigma[$0]) < abs(layout.crossCheckSigma[$1]) }) {
            layout.suspect = k
            layout.suspectErrorM = layout.crossCheckM[k]
        }
        return .success(layout)
    }

    private static func summarize(_ p: [Vec2], distances: [MeasuredDistance]) -> MarkerLayout {
        let res = distances.map { (p[$0.a] - p[$0.b]).length - $0.meters }
        let rms = (res.reduce(0) { $0 + $1 * $1 } / Double(res.count)).squareRoot()
        return MarkerLayout(positions: p, distances: distances, residualsM: res, rmsM: rms,
                            worstM: res.map(abs).max() ?? 0, crossCheckM: res.map { _ in 0 }, suspect: nil, suspectErrorM: nil)
    }

    /// Gauss–Newton (lightly damped) with marker 0 fixed at the origin and marker 1 on +x.
    /// Unknowns: x1, then (x, y) of markers 2…n−1.
    static func refine(_ start: [Vec2], distances: [MeasuredDistance]) -> [Vec2]? {
        let n = start.count, m = 1 + 2 * (n - 2)
        guard distances.count >= m else { return nil }
        var p = start
        func index(_ marker: Int, _ axis: Int) -> Int? {
            if marker == 0 { return nil }
            if marker == 1 { return axis == 0 ? 0 : nil }
            return 1 + 2 * (marker - 2) + axis
        }
        for _ in 0..<100 {
            var ata = [Double](repeating: 0, count: m * m), atb = [Double](repeating: 0, count: m)
            for d in distances {
                let v = p[d.a] - p[d.b]
                let len = v.length
                guard len > 1e-9 else { return nil }
                let r = len - d.meters
                var row = [Double](repeating: 0, count: m)
                let u = v / len
                if let i = index(d.a, 0) { row[i] += u.x }
                if let i = index(d.a, 1) { row[i] += u.y }
                if let i = index(d.b, 0) { row[i] -= u.x }
                if let i = index(d.b, 1) { row[i] -= u.y }
                for i in 0..<m where row[i] != 0 {
                    atb[i] -= row[i] * r
                    for j in 0..<m where row[j] != 0 { ata[i * m + j] += row[i] * row[j] }
                }
            }
            for i in 0..<m { ata[i * m + i] *= 1 + 1e-9; ata[i * m + i] += 1e-12 }
            guard let step = Homography.solve(ata, atb, n: m) else { return nil }
            var maxStep = 0.0
            for k in 1..<n {
                if let i = index(k, 0) { p[k].x += step[i]; maxStep = max(maxStep, abs(step[i])) }
                if let i = index(k, 1) { p[k].y += step[i]; maxStep = max(maxStep, abs(step[i])) }
            }
            if maxStep < 1e-12 { break }
        }
        return p.allSatisfy { $0.x.isFinite && $0.y.isFinite } ? p : nil
    }
}
