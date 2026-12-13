import Foundation

/// Closed-form roll on a flat surface with constant rolling resistance `a_r`.
/// Used for quick answers and as the analytic reference the simulator is tested against.
public struct FlatRoll: Sendable {
    public let rollingResistanceMps2: Double

    public init(rollingResistanceMps2: Double) {
        precondition(rollingResistanceMps2 > 0, "rolling resistance must be positive")
        self.rollingResistanceMps2 = rollingResistanceMps2
    }

    public init(stimpFt: Double) {
        self.init(rollingResistanceMps2: GreenSpeed.rollingResistanceMps2(stimpFt: stimpFt))
    }

    /// Distance rolled before stopping: `v0² / (2·a_r)`.
    public func stopDistanceM(launchSpeedMps v0: Double) -> Double {
        let v = max(0, v0)
        return v * v / (2 * rollingResistanceMps2)
    }

    /// Launch speed needed to roll exactly `distanceM`.
    public func launchSpeedMps(forDistanceM d: Double) -> Double {
        (2 * rollingResistanceMps2 * max(0, d)).squareRoot()
    }

    /// Time from launch to stop: `v0 / a_r`.
    public func timeToStopSec(launchSpeedMps v0: Double) -> Double {
        max(0, v0) / rollingResistanceMps2
    }

    /// Distance traveled after `t` seconds (clamped at the stop point).
    public func distanceM(launchSpeedMps v0: Double, atTimeSec t: Double) -> Double {
        let v = max(0, v0)
        let tc = min(max(0, t), timeToStopSec(launchSpeedMps: v))
        return v * tc - 0.5 * rollingResistanceMps2 * tc * tc
    }

    /// Speed after `t` seconds (zero once stopped).
    public func speedMps(launchSpeedMps v0: Double, atTimeSec t: Double) -> Double {
        max(0, max(0, v0) - rollingResistanceMps2 * max(0, t))
    }
}
