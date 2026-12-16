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

    /// Putter on ball: a click, a short metallic ring and a low body.
    mutating func strike(loudness: Double) -> [Float] {
        let n = Self.count(0.15)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t: Double = Double(i) / Self.sampleRate
            let click: Double = noise() * exp(-t / 0.0015)
            let ringHigh: Double = 0.55 * Self.decaySine(2350, t, 0.018)
            let ringLow: Double = 0.4 * Self.decaySine(1150, t, 0.03)
            let body: Double = 0.3 * Self.decaySine(420, t, 0.025)
            let mix: Double = 0.7 * click + ringHigh + ringLow + body
            out[i] = Float(loudness * 0.6 * mix)
        }
        return out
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

    /// The ball drops: a thunk on the bottom of the cup, then a short rattle against the liner.
    mutating func cup() -> [Float] {
        let rattles: [(at: Double, amp: Double, freq: Double)] = [(0.055, 0.7, 1750), (0.10, 0.45, 1900),
                                                                    (0.14, 0.3, 1650), (0.17, 0.18, 1800)]
        let n = Self.count(0.35)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t: Double = Double(i) / Self.sampleRate
            let thunk: Double = 0.8 * Self.decaySine(165, t, 0.045)
            let tap: Double = 0.4 * noise() * exp(-t / 0.004)
            var x: Double = thunk + tap
            for r in rattles where t >= r.at {
                let u: Double = t - r.at
                let tone: Double = 0.6 * Self.decaySine(r.freq, u, 0.009)
                let tick: Double = 0.4 * noise() * exp(-u / 0.002)
                x += r.amp * (tone + tick)
            }
            out[i] = Float(0.55 * x)
        }
        return out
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
