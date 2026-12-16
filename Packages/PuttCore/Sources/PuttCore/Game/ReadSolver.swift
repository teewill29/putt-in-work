import Foundation

/// The right read for a putt (SPEC.md "Read trainer"): the start line and speed that roll the
/// ball over the middle of the cup and, if the cup were covered, stop it `pastM` beyond.
public struct PuttRead: Equatable, Sendable {
    /// Start line, radians, absolute in the green frame.
    public var directionRad: Double
    /// Start line minus the straight line to the cup. Positive = aim left.
    public var startLineRad: Double
    /// Where to aim at the cup's distance, sideways from the cup. Positive = left.
    public var aimOffsetM: Double
    public var launchSpeedMps: Double
    /// The flat putt with the same speed: what the golfer has to "feel" on the mat (includes `pastM`).
    public var feelM: Double
    /// Straight-line distance ball to cup.
    public var distanceM: Double
    /// Height of the cup above the ball.
    public var riseM: Double
    /// The finish past the hole the read was solved for.
    public var pastM: Double
}

public enum ReadSolver {
    /// What one trial roll (no cup) did near the cup.
    struct Pass {
        /// Signed side of the cup at the ball's closest approach: positive = cup left of the ball's path.
        var sideM: Double
        /// How far past the closest approach the ball stopped, along its path; negative = short,
        /// by the straight distance still to the cup.
        var pastM: Double
    }

    static func trial(_ surface: Surface, _ sim: RollSimulator, ball: Vec2, cup: Vec2, directionRad: Double, speedMps: Double) -> Pass {
        let r = sim.simulate(on: surface, from: ball, launchSpeedMps: speedMps, directionRad: directionRad)
        let s = r.samples
        // Closest approach, refined on the segment between samples.
        var bestD = Double.infinity, bestI = 0, bestF = 0.0
        for i in 0..<(s.count - 1) {
            let a = s[i].position, b = s[i + 1].position
            let ab = b - a
            let l2 = ab.dot(ab)
            let f = l2 > 0 ? min(1, max(0, (cup - a).dot(ab) / l2)) : 0
            let d = (a + ab * f - cup).length
            if d < bestD { bestD = d; bestI = i; bestF = f }
        }
        let last = s.count - 1
        guard last > 0 else { return Pass(sideM: 0, pastM: -(cup - ball).length) }
        let a = s[bestI].position, b = s[bestI + 1].position
        let closest = a + (b - a) * bestF
        let reachedEnd = bestI == last - 1 && bestF >= 1 - 1e-9
        if reachedEnd {
            // Stopped short (or right at its closest point): side from the last heading.
            let dir = (b - a).normalized
            let toCup = cup - closest
            return Pass(sideM: dir.x * toCup.y - dir.y * toCup.x, pastM: -toCup.length)
        }
        var past = (b - closest).length
        for i in (bestI + 1)..<last { past += (s[i + 1].position - s[i].position).length }
        let dir = (b - a).length > 0 ? (b - a).normalized : (cup - ball).normalized
        let toCup = cup - closest
        return Pass(sideM: dir.x * toCup.y - dir.y * toCup.x, pastM: past)
    }

    /// The speed that, on this line, finishes `pastM` beyond the closest approach to the cup.
    static func speed(_ surface: Surface, _ sim: RollSimulator, ball: Vec2, cup: Vec2, directionRad: Double,
                      pastM: Double) -> (speedMps: Double, pass: Pass) {
        let aR = surface.rollingResistanceMps2(at: ball)
        let d = (cup - ball).length
        var lo = 0.02
        var hi = (2 * aR * (d + pastM)).squareRoot() * 1.5 + 0.3
        // Make sure `hi` gets there (steep uphill putts need more).
        var hiPass = trial(surface, sim, ball: ball, cup: cup, directionRad: directionRad, speedMps: hi)
        var grow = 0
        // Capped well above any putt (a ball sitting off the green's edge could otherwise grow
        // the trial to 10+ m/s and roll it off the map).
        while hiPass.pastM < pastM, grow < 6, hi < 8 {
            lo = hi
            hi *= 1.6
            hiPass = trial(surface, sim, ball: ball, cup: cup, directionRad: directionRad, speedMps: hi)
            grow += 1
        }
        var mid = hi, pass = hiPass
        for _ in 0..<26 {
            mid = 0.5 * (lo + hi)
            pass = trial(surface, sim, ball: ball, cup: cup, directionRad: directionRad, speedMps: mid)
            if pass.pastM < pastM { lo = mid } else { hi = mid }
            if hi - lo < 2e-5 { break }
        }
        return (mid, pass)
    }

    /// Solves the read. Returns nil when no line within ±40° of the cup gets there (not on a
    /// generated green).
    public static func solve(on surface: Surface, ball: Vec2, cup: Vec2, pastM: Double = Units.meters(fromFeet: 1),
                             riseM: Double = 0,
                             simulator: RollSimulator = RollSimulator(timeStepSec: 0.002, sampleIntervalSec: 1.0 / 60.0)) -> PuttRead? {
        let toCup = cup - ball
        let d = toCup.length
        guard d > 0.05 else { return nil }
        let straight = atan2(toCup.y, toCup.x)
        func side(_ off: Double) -> (Double, Double) {
            let v = speed(surface, simulator, ball: ball, cup: cup, directionRad: straight + off, pastM: pastM)
            return (v.pass.sideM, v.speedMps)
        }
        // Aiming further left moves the path left, so the cup ends up more to the right: side falls.
        var lo = -0.7, hi = 0.7
        let (sLo, _) = side(lo), (sHi, _) = side(hi)
        guard sLo > 0, sHi < 0 else { return nil }
        var off = 0.0, v = 0.0
        for _ in 0..<30 {
            off = 0.5 * (lo + hi)
            let (s, sp) = side(off)
            v = sp
            if s > 0 { lo = off } else { hi = off }
            if hi - lo < 1e-6 { break }
        }
        let aR = surface.rollingResistanceMps2(at: ball)
        return PuttRead(directionRad: straight + off, startLineRad: off, aimOffsetM: d * tan(off), launchSpeedMps: v,
                        feelM: v * v / (2 * aR), distanceM: d, riseM: riseM, pastM: pastM)
    }

    /// Solves the read on a green (rise taken from the green's heights).
    public static func solve(green: Green, ball: Vec2, cup: Vec2, pastM: Double = Units.meters(fromFeet: 1)) -> PuttRead? {
        solve(on: green, ball: ball, cup: cup, pastM: pastM, riseM: green.rise(from: ball, to: cup))
    }
}
