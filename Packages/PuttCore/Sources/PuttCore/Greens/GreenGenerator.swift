import Foundation

/// Procedural greens (PHYSICS.md section 8). Seeded: the same seed gives the same green.
public enum GreenGenerator {
    public struct Limits: Sendable {
        public var maxSlope = 0.05
        public var maxCupSlope = 0.03
        public var cupFlatRadiusM = 1.0
        public var minCups = 4
        public var maxCups = 6
        public var cupEdgeClearanceM = 1.5
        public var cupSpacingM = 4.0
        public init() {}
    }

    /// Grid spacing of generated greens. Features are ≥ 1.5 m across, and the bicubic sampling
    /// keeps the slope smooth between nodes.
    public static let cellSizeM = 0.25
    /// Fringe around the outline covered by the height map.
    public static let marginM = 4.0

    /// Generates a green; re-rolls internally (deterministically) until it meets the limits.
    public static func make(seed: UInt64, stimpFt: Double = 10, name: String? = nil, limits: Limits = Limits()) -> Green {
        var rng = SplitMix64(seed: seed)
        for attempt in 0..<200 {
            if let g = attemptGreen(rng: &rng, seed: seed, stimpFt: stimpFt, name: name ?? "Green \(seed % 10000)",
                                    limits: limits) {
                return g
            }
            _ = attempt
        }
        // Practically unreachable; a gentle plain tilt always passes.
        return plain(seed: seed, stimpFt: stimpFt)
    }

    // MARK: Pieces

    private static func uniform(_ rng: inout SplitMix64, _ lo: Double, _ hi: Double) -> Double {
        lo + (hi - lo) * Double(rng.next() >> 11) / Double(1 << 53)
    }

    /// Superellipse outline with low-frequency noise on the radius, scaled to `areaM2`, long axis along x.
    static func outline(_ rng: inout SplitMix64, areaM2: Double, points: Int = 120) -> [Vec2] {
        let n = uniform(&rng, 2.4, 4.0)
        let aspect = uniform(&rng, 1.15, 1.6)
        var harmonics: [(k: Double, amp: Double, phase: Double)] = []
        for k in 2...4 { harmonics.append((Double(k), uniform(&rng, 0, 0.07 / Double(k - 1)), uniform(&rng, 0, 2 * .pi))) }
        var pts: [Vec2] = []
        for i in 0..<points {
            let t = 2 * Double.pi * Double(i) / Double(points)
            let c = cos(t), s = sin(t)
            // Superellipse radius for direction t with semi-axes (aspect, 1).
            let r0 = 1 / pow(pow(abs(c) / aspect, n) + pow(abs(s), n), 1 / n)
            var r = r0
            for h in harmonics { r *= 1 + h.amp * sin(h.k * t + h.phase) }
            pts.append(Vec2(r * c, r * s))
        }
        let g = Green(name: "", stimpFt: 10, outline: pts,
                      heights: HeightGrid(origin: .zero, cellSizeM: 1, cols: 2, rows: 2, heightsM: [0, 0, 0, 0]), cups: [])
        let k = (areaM2 / g.areaM2).squareRoot()
        return pts.map { $0 * k }
    }

    private static func attemptGreen(rng: inout SplitMix64, seed: UInt64, stimpFt: Double, name: String, limits: Limits) -> Green? {
        let shape = outline(&rng, areaM2: uniform(&rng, 450, 650))
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        for p in shape { lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) }
        let tmp = Green(name: "", stimpFt: stimpFt, outline: shape,
                        heights: HeightGrid(origin: .zero, cellSizeM: 1, cols: 2, rows: 2, heightsM: [0, 0, 0, 0]), cups: [])
        func randomInside(_ inset: Double) -> Vec2 {
            for _ in 0..<500 {
                let p = Vec2(uniform(&rng, lo.x, hi.x), uniform(&rng, lo.y, hi.y))
                if tmp.insetDistance(p) >= inset { return p }
            }
            return .zero
        }

        // Height: base tilt + mounds/hollows + optional tier.
        let tilt = uniform(&rng, 0.01, 0.025)
        let tiltDir = Vec2.unit(angleRad: uniform(&rng, 0, 2 * .pi))
        var mounds: [(c: Vec2, a: Double, s: Double)] = []
        for _ in 0..<Int(uniform(&rng, 2, 6)) {
            let a = uniform(&rng, 0.05, 0.25) * (rng.next() % 2 == 0 ? 1 : -1)
            mounds.append((randomInside(1), a, uniform(&rng, 2, 6)))
        }
        var tier: (p: Vec2, n: Vec2, rise: Double, width: Double)?
        if rng.next() % 2 == 0 {
            tier = (randomInside(4), Vec2.unit(angleRad: uniform(&rng, 0, 2 * .pi)), uniform(&rng, 0.15, 0.4), uniform(&rng, 1.5, 3))
        }
        func h(_ p: Vec2) -> Double {
            var z = tilt * p.dot(tiltDir)
            for m in mounds {
                let d = p - m.c
                z += m.a * exp(-d.dot(d) / (2 * m.s * m.s))
            }
            if let t = tier {
                let u = min(1, max(0, ((p - t.p).dot(t.n) + t.width / 2) / t.width))
                z += t.rise * u * u * (3 - 2 * u)
            }
            return z
        }
        let m = Vec2(marginM, marginM)
        let grid = HeightGrid(min: lo - m, max: hi + m, cellSizeM: cellSizeM, height: h)
        var green = Green(name: name, seed: seed, stimpFt: stimpFt, outline: shape, heights: grid, cups: [])

        // Limit: slope under 5 % anywhere on the green (checked at every node inside and half-way between).
        let step = cellSizeM / 2
        var y = lo.y
        while y <= hi.y {
            var x = lo.x
            while x <= hi.x {
                let p = Vec2(x, y)
                if green.contains(p), green.gradient(at: p).length >= limits.maxSlope { return nil }
                x += step
            }
            y += step
        }

        // Cups: flat enough within 1 m, clear of the edge, spread out.
        var cups: [Vec2] = []
        for _ in 0..<400 where cups.count < limits.maxCups {
            let c = randomInside(limits.cupEdgeClearanceM)
            guard green.insetDistance(c) >= limits.cupEdgeClearanceM,
                  cups.allSatisfy({ ($0 - c).length >= limits.cupSpacingM }),
                  maxSlope(green, around: c, radius: limits.cupFlatRadiusM) < limits.maxCupSlope else { continue }
            cups.append(c)
        }
        guard cups.count >= limits.minCups else { return nil }
        green.cups = cups
        return green
    }

    /// Steepest slope within `radius` of `c` (rings every 0.25 m).
    public static func maxSlope(_ g: Green, around c: Vec2, radius: Double) -> Double {
        var worst = g.gradient(at: c).length
        var r = 0.25
        while r <= radius + 1e-9 {
            for k in 0..<16 {
                worst = max(worst, g.gradient(at: c + Vec2.unit(angleRad: Double(k) * .pi / 8) * r).length)
            }
            r += 0.25
        }
        return worst
    }

    static func plain(seed: UInt64, stimpFt: Double) -> Green {
        var rng = SplitMix64(seed: seed ^ 0xA5A5)
        let shape = outline(&rng, areaM2: 550)
        let grid = HeightGrid(min: Vec2(-20, -16), max: Vec2(20, 16), cellSizeM: cellSizeM) { $0.x * 0.01 }
        return Green(name: "Green \(seed % 10000)", seed: seed, stimpFt: stimpFt, outline: shape, heights: grid,
                     cups: [Vec2(-6, 0), Vec2(6, 0), Vec2(0, 5), Vec2(0, -5)])
    }

    /// A start spot for a putt to `cup`: inside the green, at least 0.5 m from the edge, at a
    /// distance within `bandM` of the cup (PHYSICS.md section 8). Nil if none was found.
    public static func startSpot(on g: Green, cup: Vec2, bandM: ClosedRange<Double>, rng: inout SplitMix64) -> Vec2? {
        for _ in 0..<2000 {
            let d = uniform(&rng, bandM.lowerBound, bandM.upperBound)
            let p = cup + Vec2.unit(angleRad: uniform(&rng, 0, 2 * .pi)) * d
            if g.insetDistance(p) >= 0.5 { return p }
        }
        return nil
    }
}
