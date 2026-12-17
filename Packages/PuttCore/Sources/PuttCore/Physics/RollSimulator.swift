import Foundation

/// One recorded point along a simulated roll.
public struct RollSample: Equatable, Sendable {
    public var timeSec: Double
    public var position: Vec2
    public var velocity: Vec2
}

public struct RollResult: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Ball came to rest.
        case stopped
        /// Simulation hit `maxDurationSec` with the ball still moving.
        case timedOut
        /// The ball dropped into the cup (PHYSICS.md section 3).
        case holed
    }

    public var outcome: Outcome
    public var finalPosition: Vec2
    public var durationSec: Double
    /// Path length actually rolled, meters.
    public var pathLengthM: Double
    /// Samples every `sampleIntervalSec`, plus the final state. For rendering and replay.
    public var samples: [RollSample]
    /// Which of the cups it dropped in (index into the `cups` given to the simulator), when holed.
    public var cupIndex: Int? = nil
}

/// Time-stepped roll simulation: `a = −a_r · v̂ − (5/7) · g · ∇h`.
///
/// Integration: velocity is updated first (semi-implicit), then position moves by the
/// average of old and new velocity. That is exact for constant acceleration (flat ground)
/// and second-order otherwise. If friction would reverse the ball within a step, the step
/// is cut at the moment of zero speed.
///
/// Seam for later phases: walls (Phase 4) hook in per step, next to the cup check.
public struct RollSimulator: Sendable {
    public var timeStepSec: Double
    public var sampleIntervalSec: Double
    public var maxDurationSec: Double

    public init(timeStepSec: Double = 0.001, sampleIntervalSec: Double = 1.0 / 120.0, maxDurationSec: Double = 30) {
        precondition(timeStepSec > 0 && sampleIntervalSec > 0 && maxDurationSec > 0)
        self.timeStepSec = timeStepSec
        self.sampleIntervalSec = sampleIntervalSec
        self.maxDurationSec = maxDurationSec
    }

    public func simulate(on surface: Surface, from start: Vec2, launchSpeedMps: Double, directionRad: Double,
                         cup: Vec2? = nil) -> RollResult {
        simulate(on: surface, from: start, initialVelocity: Vec2.unit(angleRad: directionRad) * max(0, launchSpeedMps), cup: cup)
    }

    /// Time a ball must spend over the hole to drop about a ball radius: √(2·R_b / g).
    public static let dropTimeSec = (2 * Ball.radiusM / Physics.gravityMps2).squareRoot()

    /// Share of the outward speed left after the ball climbs over the far rim (owner, Dec 17
    /// 2026: lip-outs). An estimate, to tune against real lip-outs: the rim is a hard edge and the
    /// ball strikes it partly from below.
    public static let rimOutwardKeep = 0.7
    /// Share of the speed along the rim that survives the rub on the lip (estimate).
    public static let rimAlongKeep = 0.9

    /// How far the ball's center has dropped below the green after `overHoleSec` over the hole,
    /// when its center got at most `maxInsideM` inside the rim. It can't fall faster than free
    /// fall, and while its center is less than a ball radius inside it rests on the rim edge, so
    /// it can sink no lower than R_b − √(R_b² − s²): a ball that only clips the edge barely dips.
    public static func dropDepthM(overHoleSec: Double, maxInsideM: Double) -> Double {
        let free = 0.5 * Physics.gravityMps2 * overHoleSec * overHoleSec
        guard maxInsideM < Ball.radiusM else { return free }
        let s = max(0, maxInsideM)
        let onRim = Ball.radiusM - (Ball.radiusM * Ball.radiusM - s * s).squareRoot()
        return min(free, onRim)
    }

    /// The ball's center reaches the far rim having dropped `dropM`: it climbs back out only if
    /// its speed away from the cup (along `outward`, the rim's normal there) can lift it,
    /// ½·(7/5)·v_n² > g·drop (it pivots on the rim edge, so it carries its rolling inertia). Then
    /// it leaves with what's left of v_n, cut by `rimOutwardKeep`, and its speed along the rim
    /// cut by `rimAlongKeep`: losing most of v_n turns it around the cup (the spin-out or the
    /// horseshoe). nil = it can't climb out: holed.
    public static func rimExit(velocity v: Vec2, outward n: Vec2, dropM: Double) -> Vec2? {
        let vn = v.dot(n)
        let vt = v - n * vn
        let left = vn * vn - (10.0 / 7.0) * Physics.gravityMps2 * max(0, dropM)
        guard vn > 0, left > 0 else { return nil }
        return n * (left.squareRoot() * rimOutwardKeep) + vt * rimAlongKeep
    }

    /// Rolls the ball until it stops, drops into `cup` (if given) or times out.
    ///
    /// Cup (PHYSICS.md section 3): while the ball's center is over the hole there's no friction
    /// or slope force, it moves straight while it drops (`dropDepthM`). It's holed once it has
    /// dropped a ball radius, or if it stops there. Reaching the far rim sooner, it must climb
    /// out (`rimExit`): too slow and it falls back in; otherwise it lips out, slower and turned
    /// around the cup, and the roll carries on (into another cup, in cup pong).
    /// Further than any putt: a roll past this from its start is stopped (reported timed out).
    static let runawayM = 200.0

    public func simulate(on surface: Surface, from start: Vec2, initialVelocity: Vec2, cup: Vec2? = nil) -> RollResult {
        simulate(on: surface, from: start, initialVelocity: initialVelocity, cups: cup.map { [$0] } ?? [])
    }

    /// The same with several cups (cup pong's rack). Cups must not overlap. Each one acts on its
    /// own exactly like the single cup: a ball crossing one without dropping rolls on, and can
    /// drop in the next.
    public func simulate(on surface: Surface, from start: Vec2, launchSpeedMps: Double, directionRad: Double,
                         cups: [Vec2]) -> RollResult {
        simulate(on: surface, from: start, initialVelocity: Vec2.unit(angleRad: directionRad) * max(0, launchSpeedMps), cups: cups)
    }

    public func simulate(on surface: Surface, from start: Vec2, initialVelocity: Vec2, cups: [Vec2]) -> RollResult {
        let dt = timeStepSec
        let g = Physics.gravityMps2
        let k = Physics.rollingSlopeFactor

        var p = start
        var v = initialVelocity
        var t = 0.0
        var pathLength = 0.0
        var samples = [RollSample(timeSec: 0, position: p, velocity: v)]
        var nextSampleT = sampleIntervalSec
        // The cup the ball's center is over, how long it's been there and how far inside the rim it got.
        var overHole: (cup: Int, sec: Double, maxInsideM: Double)?

        func holeIndex(_ p: Vec2) -> Int? { cups.firstIndex { (p - $0).length < Cup.radiusM } }

        func isAtRest(_ p: Vec2, _ v: Vec2) -> Bool {
            guard v.length < Physics.stopSpeedMps else { return false }
            return k * g * surface.gradient(at: p).length <= surface.rollingResistanceMps2(at: p)
        }

        while t < maxDurationSec {
            if let hole = holeIndex(p) {
                // Falling: straight line, no forces, until it drops or reaches the far rim.
                let c = cups[hole]
                var over = overHole?.cup == hole ? overHole! : (cup: hole, sec: 0.0, maxInsideM: 0.0)
                over.maxInsideM = max(over.maxInsideM, Cup.radiusM - (p - c).length)
                if Self.dropDepthM(overHoleSec: over.sec, maxInsideM: over.maxInsideM) >= Ball.radiusM
                    || v.length < Physics.stopSpeedMps {
                    samples.append(RollSample(timeSec: t, position: p, velocity: v))
                    return RollResult(outcome: .holed, finalPosition: p, durationSec: t, pathLengthM: pathLength,
                                      samples: samples, cupIndex: hole)
                }
                let before = p
                let dp = v * dt
                p += dp
                pathLength += dp.length
                t += dt
                over.sec += dt
                overHole = over
                if (p - c).length >= Cup.radiusM {
                    // The far rim: climb out (lip-out) or fall back in.
                    let n = (p - c).normalized
                    let drop = Self.dropDepthM(overHoleSec: over.sec, maxInsideM: over.maxInsideM)
                    guard let out = Self.rimExit(velocity: v, outward: n, dropM: drop) else {
                        samples.append(RollSample(timeSec: t, position: before, velocity: .zero))
                        return RollResult(outcome: .holed, finalPosition: before, durationSec: t, pathLengthM: pathLength,
                                          samples: samples, cupIndex: hole)
                    }
                    p = c + n * (Cup.radiusM + 1e-4)
                    v = out
                    overHole = nil
                    samples.append(RollSample(timeSec: t, position: p, velocity: v))
                    continue
                }
                if t >= nextSampleT {
                    samples.append(RollSample(timeSec: t, position: p, velocity: v))
                    nextSampleT += sampleIntervalSec
                }
                continue
            }
            overHole = nil
            if isAtRest(p, v) {
                samples.append(RollSample(timeSec: t, position: p, velocity: .zero))
                return RollResult(outcome: .stopped, finalPosition: p, durationSec: t, pathLengthM: pathLength, samples: samples)
            }

            let aR = surface.rollingResistanceMps2(at: p)
            let slopeAccel = surface.gradient(at: p) * (-k * g)
            let speed = v.length

            var stepDt = dt
            var vNew: Vec2
            if speed > 0 {
                let dir = v / speed
                // Time until friction alone would bring the ball to zero along `dir`.
                let alongAccel = -aR + slopeAccel.dot(dir)
                if alongAccel < 0, speed / -alongAccel < dt, slopeAccel.length <= aR {
                    stepDt = speed / -alongAccel
                    vNew = .zero
                } else {
                    vNew = v + (dir * -aR + slopeAccel) * dt
                    // Friction must not reverse the ball: if it would, stop it.
                    if vNew.dot(dir) < 0, slopeAccel.length <= aR { vNew = .zero }
                }
            } else {
                // At rest on a slope too steep to hold: gravity starts it rolling.
                vNew = slopeAccel * dt
            }

            let dp = (v + vNew) * (0.5 * stepDt)
            // A runaway (a solver's trial speed far off the green onto extrapolated ground): stop
            // here rather than let the numbers overflow (build 47's snapshot run trapped on one).
            let next = p + dp
            guard next.x.isFinite, next.y.isFinite, vNew.x.isFinite, vNew.y.isFinite,
                  (next - start).length < Self.runawayM else { break }
            p = next
            pathLength += dp.length
            v = vNew
            t += stepDt

            if t >= nextSampleT {
                samples.append(RollSample(timeSec: t, position: p, velocity: v))
                nextSampleT += sampleIntervalSec
            }
        }

        samples.append(RollSample(timeSec: t, position: p, velocity: v))
        return RollResult(outcome: .timedOut, finalPosition: p, durationSec: t, pathLengthM: pathLength, samples: samples)
    }
}
