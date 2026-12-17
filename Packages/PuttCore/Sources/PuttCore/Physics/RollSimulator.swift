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

    /// Rolls the ball until it stops, drops into `cup` (if given) or times out.
    ///
    /// Cup (PHYSICS.md section 3): while the ball's center is over the hole there's no friction
    /// or slope force, it moves straight. It's holed after `dropTimeSec` over the hole, or if it
    /// stops there; leaving the hole sooner is a lip-out and the roll carries on.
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
        var overHoleSec = 0.0

        func holeIndex(_ p: Vec2) -> Int? { cups.firstIndex { (p - $0).length < Cup.radiusM } }

        func isAtRest(_ p: Vec2, _ v: Vec2) -> Bool {
            guard v.length < Physics.stopSpeedMps else { return false }
            return k * g * surface.gradient(at: p).length <= surface.rollingResistanceMps2(at: p)
        }

        while t < maxDurationSec {
            if let hole = holeIndex(p) {
                // Falling: straight line, no forces, until it drops or crosses the far edge.
                if overHoleSec >= Self.dropTimeSec || v.length < Physics.stopSpeedMps {
                    samples.append(RollSample(timeSec: t, position: p, velocity: v))
                    return RollResult(outcome: .holed, finalPosition: p, durationSec: t, pathLengthM: pathLength,
                                      samples: samples, cupIndex: hole)
                }
                let dp = v * dt
                p += dp
                pathLength += dp.length
                t += dt
                overHoleSec += dt
                if t >= nextSampleT {
                    samples.append(RollSample(timeSec: t, position: p, velocity: v))
                    nextSampleT += sampleIntervalSec
                }
                continue
            }
            overHoleSec = 0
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
