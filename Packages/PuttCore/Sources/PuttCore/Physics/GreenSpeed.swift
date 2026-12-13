import Foundation

/// Converts between stimpmeter readings and rolling resistance.
/// `a_r = v_s² / (2 · S)`, S = stimp distance in meters.
public enum GreenSpeed {
    /// Rolling resistance (deceleration, m/s²) for a stimp reading in feet.
    public static func rollingResistanceMps2(stimpFt: Double) -> Double {
        precondition(stimpFt > 0, "stimp must be positive")
        let stimpM = Units.meters(fromFeet: stimpFt)
        let vs = Physics.stimpReleaseSpeedMps
        return vs * vs / (2 * stimpM)
    }

    /// Stimp reading (feet) for a given rolling resistance.
    public static func stimpFt(rollingResistanceMps2 aR: Double) -> Double {
        precondition(aR > 0, "rolling resistance must be positive")
        let vs = Physics.stimpReleaseSpeedMps
        return Units.feet(fromMeters: vs * vs / (2 * aR))
    }
}
