import Foundation

/// A putt with a measured finish: the camera's roll-out speed (`ShotMeasurement.rollOutSpeedMps`,
/// the roll traced back to the address) and how far the ball really rolled (address center to
/// rest center, along the mat).
public struct MeasuredRoll: Codable, Equatable, Sendable {
    public var speedMps: Double
    public var restDistanceM: Double

    public init(speedMps: Double, restDistanceM: Double) {
        self.speedMps = speedMps
        self.restDistanceM = restDistanceM
    }

    /// A tape reading from the start mark to the near edge of the stopped ball, turned into
    /// center-to-center distance (the ball sat centered on the mark at address).
    public static func restDistanceM(toBackOfBallM back: Double) -> Double { back + Ball.radiusM }
}

/// The surface's real speed from putts whose finish was measured with a tape.
///
/// Model: rest distance = k·v², i.e. constant rolling resistance `a = 1/(2k)`, with v the roll-out
/// speed (the roll traced back to the address, so the skid is already accounted for). This is
/// the stimp-comparable resistance. A trend in the per-putt values (short putts reading faster
/// or slower than long ones) shows where that stops holding: on the owner's mat the resistance
/// grows with speed (about 0.15 + 0.22·v m/s², Dec 2026), which a constant can't follow.
public struct MatSpeedFit: Equatable, Sendable {
    public let rollingResistanceMps2: Double
    public let count: Int
    /// Measured minus predicted rest distance, per sample (meters), in input order.
    public let residualsM: [Double]
    /// RMS of residual / measured distance.
    public let rmsRelativeError: Double
    /// Rolling resistance implied by each putt alone (m/s²), in input order.
    public let perPuttResistanceMps2: [Double]

    public var stimpFt: Double { GreenSpeed.stimpFt(rollingResistanceMps2: rollingResistanceMps2) }
    public var roll: FlatRoll { FlatRoll(rollingResistanceMps2: rollingResistanceMps2) }

    /// Below this many samples there's no fit; with fewer than 3 there's no check of it either.
    public static let minimumSamples = 2

    /// Fits `k` minimizing relative errors (a 2 ft putt counts as much as an 8 ft one).
    /// Samples with non-positive speed or distance are ignored.
    public static func fit(_ samples: [MeasuredRoll]) -> MatSpeedFit? {
        let good = samples.filter { $0.speedMps > 0.05 && $0.restDistanceM > 0.05 }
        guard good.count >= minimumSamples else { return nil }
        var num = 0.0, den = 0.0
        for s in good {
            let q = s.speedMps * s.speedMps / s.restDistanceM
            num += q
            den += q * q
        }
        guard den > 0 else { return nil }
        let k = num / den
        let a = 1 / (2 * k)
        var res: [Double] = []
        var rel2 = 0.0
        for s in good {
            let r = s.restDistanceM - k * s.speedMps * s.speedMps
            res.append(r)
            rel2 += (r / s.restDistanceM) * (r / s.restDistanceM)
        }
        return MatSpeedFit(rollingResistanceMps2: a, count: good.count, residualsM: res,
                           rmsRelativeError: (rel2 / Double(good.count)).squareRoot(),
                           perPuttResistanceMps2: good.map { $0.speedMps * $0.speedMps / (2 * $0.restDistanceM) })
    }
}
