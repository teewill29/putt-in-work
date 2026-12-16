import Foundation

/// The course sounds as plain sample arrays (mono, 44.1 kHz), Foundation only, so the math
/// builds and can be checked off the Mac. Every expression is typed and split up: the Swift
/// type checker gave up on one long untyped line in build 42.
struct Synth {
    static let sampleRate: Double = 44_100
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// Uniform noise in −1…1 (SplitMix64).
    mutating func noise() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        let unit: Double = Double(z >> 11) / Double(UInt64(1) << 53)
        return 2 * unit - 1
    }

    /// Uniform in a…b.
    mutating func uniform(_ a: Double, _ b: Double) -> Double {
        let u: Double = 0.5 * (noise() + 1)
        return a + (b - a) * u
    }

    private static func count(_ seconds: Double) -> Int { max(1, Int(seconds * sampleRate)) }

    private static func decaySine(_ freq: Double, _ t: Double, _ tau: Double) -> Double {
        let phase: Double = 2 * Double.pi * freq * t
        return sin(phase) * exp(-t / tau)
    }

    /// The roll: low-passed noise whose loudness follows the ball's speed. `speeds` are
    /// (time s, speed m/s) samples of the putt.
    mutating func roll(speeds: [(timeSec: Double, speedMps: Double)]) -> [Float] {
        guard let last = speeds.last else { return [] }
        let v0: Double = max(0.05, speeds.first?.speedMps ?? 1)
        let level: Double = 0.6 + 0.4 * min(1, v0 / 2)
        let n = Self.count(last.timeSec + 0.05)
        var out = [Float](repeating: 0, count: n)
        var lp: Double = 0
        var lp2: Double = 0
        var k = 0
        for i in 0..<n {
            let t: Double = Double(i) / Self.sampleRate
            while k + 1 < speeds.count && speeds[k + 1].timeSec <= t { k += 1 }
            let v: Double = k + 1 < speeds.count ? speeds[k].speedMps : 0
            let speedShape: Double = pow(min(1, v / v0), 0.8)
            let fadeIn: Double = min(1, t / 0.03)
            // Two one-pole low-passes, about 300 Hz.
            let x: Double = noise()
            lp += 0.045 * (x - lp)
            lp2 += 0.045 * (lp - lp2)
            let y: Double = 2.0 * speedShape * fadeIn * lp2 * level
            out[i] = Float(y)
        }
        return out
    }

    /// The ball drops in the cup (owner, after build 47: the old one was "a plunk", he wants the
    /// real rattle). Built from what happens: a fast ball clacks off the back of the liner first;
    /// the ball falls about 10 cm onto the liner's floor and bounces with a restitution near 0.5,
    /// so the gaps between hits shrink geometrically into a rattle; between bounces it ticks off
    /// the wall; then it rolls round the floor's edge for a moment. Each hit rings the liner's
    /// modes (hard plastic, short decays, 1–6 kHz) and the cup's air column (a tube closed at the
    /// bottom, about 10 cm deep: ~650 Hz), with a sharp contact click. No low thunk: that was the
    /// plunk. Randomized every drop so it never sounds canned.
    mutating func cup(entrySpeedMps: Double) -> [Float] {
        let g: Double = 9.81
        var hits: [CupHit] = []
        var t: Double = 0
        let v: Double = max(0, entrySpeedMps)
        if v > 0.55 {
            // Hot putt: hits the back of the liner before it drops.
            hits.append(CupHit(at: 0, amp: min(1, 0.35 + v / 2.2), wall: true))
            t = uniform(0.025, 0.04)
        }
        t += uniform(0.11, 0.14)  // the fall to the floor
        var impact: Double = (2 * g * 0.09).squareRoot()
        let v0: Double = impact
        let e: Double = uniform(0.42, 0.55)
        while t < 0.75 {
            hits.append(CupHit(at: t, amp: impact / v0, wall: false))
            let gap: Double = 2 * e * impact / g
            if gap < 0.006 { break }
            if noise() > -0.3 {
                // A glancing tick off the wall somewhere in the bounce.
                let at: Double = t + gap * uniform(0.25, 0.75)
                hits.append(CupHit(at: at, amp: (impact / v0) * uniform(0.12, 0.3), wall: true))
            }
            t += gap
            impact *= e
        }
        // Settling: the ball runs round the floor's edge, small ticks fading out.
        var s: Double = t + 0.01
        var level: Double = 0.07
        while level > 0.01 {
            hits.append(CupHit(at: s, amp: level, wall: noise() > 0))
            s += uniform(0.012, 0.03)
            level *= uniform(0.7, 0.88)
        }
        let n = Self.count(s + 0.15)
        var out = [Double](repeating: 0, count: n)
        for h in hits { render(h, into: &out) }
        let peak: Double = out.reduce(0) { max($0, abs($1)) }
        let scale: Double = peak > 0 ? 0.75 / peak : 0
        return out.map { Float($0 * scale) }
    }

    private struct CupHit {
        var at: Double
        var amp: Double
        var wall: Bool
    }

    /// One contact: liner modes + air column + click, softer hits duller.
    private mutating func render(_ h: CupHit, into out: inout [Double]) {
        let floorModes: [(Double, Double, Double)] = [(1180, 0.030, 1.0), (2450, 0.020, 0.75),
                                                      (3900, 0.013, 0.55), (5700, 0.008, 0.4)]
        let wallModes: [(Double, Double, Double)] = [(2100, 0.018, 0.8), (3350, 0.011, 0.6),
                                                     (5200, 0.007, 0.45)]
        let modes = h.wall ? wallModes : floorModes
        let detune: [Double] = modes.map { _ in uniform(0.97, 1.03) }
        let air: Double = uniform(620, 700)
        let airAmp: Double = h.wall ? 0.25 : 0.6
        let bright: Double = h.amp.squareRoot()
        let start = Int(h.at * Self.sampleRate)
        let len = Self.count(0.12)
        var prev: Double = 0
        for k in 0..<len {
            let i = start + k
            if i >= out.count { break }
            let u: Double = Double(k) / Self.sampleRate
            var x: Double = 0
            for (m, mode) in modes.enumerated() {
                let weight: Double = mode.2 * (m == 0 ? 1 : bright)
                x += weight * Self.decaySine(mode.0 * detune[m], u, mode.1)
            }
            x += airAmp * Self.decaySine(air, u, 0.035)
            let nz: Double = noise()
            let click: Double = (nz - prev) * exp(-u / 0.0006)
            prev = nz
            x += 0.5 * click
            out[i] += h.amp * x
        }
    }

    /// A soft breeze that loops without a seam (the swell starts and ends at the same level).
    mutating func breeze(seconds: Double) -> [Float] {
        let n = Self.count(seconds)
        var out = [Float](repeating: 0, count: n)
        var lp: Double = 0
        for i in 0..<n {
            let t: Double = Double(i) / Self.sampleRate
            let x: Double = noise()
            lp += 0.01 * (x - lp)
            let swell: Double = 0.6 + 0.4 * sin(2 * Double.pi * t / seconds)
            out[i] = Float(1.5 * lp * swell)
        }
        return out
    }

    /// A bird: two to five quick chirps, each a short sweep.
    mutating func chirp() -> [Float] {
        let chirps: Int = 2 + Int(uniform(0, 3.99))
        let f0: Double = uniform(2800, 4600)
        let sweep: Double = uniform(-1500, 1500)
        let len: Double = uniform(0.05, 0.12)
        let gap: Double = uniform(0.03, 0.09)
        let period: Double = len + gap
        let n = Self.count(Double(chirps) * period)
        var out = [Float](repeating: 0, count: n)
        var phase: Double = 0
        for i in 0..<n {
            let t: Double = Double(i) / Self.sampleRate
            let u: Double = t.truncatingRemainder(dividingBy: period)
            guard u < len else { continue }
            let vibrato: Double = 120 * sin(2 * Double.pi * 45 * u)
            let f: Double = f0 + sweep * (u / len) + vibrato
            phase += 2 * Double.pi * f / Self.sampleRate
            let env: Double = sin(Double.pi * u / len)
            out[i] = Float(0.12 * env * env * sin(phase))
        }
        return out
    }
}
