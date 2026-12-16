import Foundation

public enum FixtureConstants {
    public static let ballRadiusM = 0.021335
}

/// Ball at rest at `addressM` until `impactTimeSec`, then (optionally) skids at `skidDecelMps2`
/// until it has slowed to `rollFraction` of the launch speed (5/7: a ball launched without spin
/// rolls once friction has spun it up), then rolls in a straight line at constant deceleration
/// until it stops.
public struct BallMotion: Equatable, Codable, Sendable {
    public var addressX: Double
    public var addressY: Double
    /// Launch direction, radians counter-clockwise from +x (the target line). Positive = left.
    public var directionRad: Double
    public var launchSpeedMps: Double
    public var decelMps2: Double
    public var impactTimeSec: Double
    /// Sliding deceleration right after impact; nil = no skid.
    public var skidDecelMps2: Double?
    public var rollFraction: Double?

    public init(addressX: Double = 0, addressY: Double = 0, directionRad: Double, launchSpeedMps: Double,
                decelMps2: Double, impactTimeSec: Double, skidDecelMps2: Double? = nil, rollFraction: Double? = nil) {
        self.addressX = addressX
        self.addressY = addressY
        self.directionRad = directionRad
        self.launchSpeedMps = launchSpeedMps
        self.decelMps2 = decelMps2
        self.impactTimeSec = impactTimeSec
        self.skidDecelMps2 = skidDecelMps2
        self.rollFraction = rollFraction
    }

    /// Skid duration and the speed it ends at.
    private var skid: (sec: Double, endSpeed: Double) {
        guard let a = skidDecelMps2, a > 0 else { return (0, launchSpeedMps) }
        let end = launchSpeedMps * (rollFraction ?? 5.0 / 7.0)
        return ((launchSpeedMps - end) / a, end)
    }

    /// Distance rolled at time t.
    public func distance(at t: Double) -> Double {
        let dt = t - impactTimeSec
        guard dt > 0 else { return 0 }
        let (ts, v1) = skid
        if dt <= ts { return launchSpeedMps * dt - 0.5 * (skidDecelMps2 ?? 0) * dt * dt }
        let s1 = launchSpeedMps * ts - 0.5 * (skidDecelMps2 ?? 0) * ts * ts
        let dr = dt - ts
        guard decelMps2 > 0 else { return s1 + v1 * dr }
        let tc = min(dr, v1 / decelMps2)
        return s1 + v1 * tc - 0.5 * decelMps2 * tc * tc
    }

    /// Ball speed at time t.
    public func speed(at t: Double) -> Double {
        let dt = t - impactTimeSec
        guard dt > 0 else { return 0 }
        let (ts, v1) = skid
        if dt <= ts { return launchSpeedMps - (skidDecelMps2 ?? 0) * dt }
        return max(0, v1 - decelMps2 * (dt - ts))
    }

    /// Ball center (on the mat plane, z = radius above it) at time t.
    public func center(at t: Double) -> Vec3 {
        let s = distance(at: t)
        return Vec3(addressX + s * cos(directionRad), addressY + s * sin(directionRad), FixtureConstants.ballRadiusM)
    }
}

/// A putter head seen from above: a dark rectangle at `topHeightM`, optionally with a white
/// alignment line, moving along +x. Its face (front edge) touches the ball at impact.
public struct PutterMotion: Equatable, Codable, Sendable {
    /// Heel-to-toe length (along y).
    public var lengthM: Double = 0.10
    /// Front-to-back depth (along x).
    public var depthM: Double = 0.03
    public var topHeightM: Double = 0.025
    public var luma: Double = 35
    public var alignmentLineWidthM: Double = 0.002
    public var alignmentLineLuma: Double = 220
    /// Putter speed at impact.
    public var impactSpeedMps: Double
    /// Deceleration after impact (follow-through).
    public var followDecelMps2: Double = 4
    public var impactTimeSec: Double
    /// Face x at impact (ball address x − ball radius).
    public var impactFaceX: Double
    public var centerY: Double
    /// Optional real stroke: the putter appears at `arriveSec`, rests `restGapM` behind the ball,
    /// takes a backswing of `backswingM` over `backswingSec`, then accelerates into impact.
    /// Nil = the putter just sweeps in from far behind at impact speed.
    public var arriveSec: Double?
    public var backswingM: Double?
    public var backswingSec: Double = 0.6
    public var restGapM: Double = 0.003

    public init(impactSpeedMps: Double, impactTimeSec: Double, impactFaceX: Double, centerY: Double) {
        self.impactSpeedMps = impactSpeedMps
        self.impactTimeSec = impactTimeSec
        self.impactFaceX = impactFaceX
        self.centerY = centerY
    }

    public func faceX(at t: Double) -> Double {
        let dt = t - impactTimeSec
        if dt <= 0, let a = backswingM, a > 0, impactSpeedMps > 0 {
            // Forward swing from rest at the top with constant acceleration: impact speed at the ball.
            let tf = 2 * a / impactSpeedMps
            let tTop = impactTimeSec - tf, tRest = tTop - backswingSec
            if t >= tTop { let u = t - tTop; return impactFaceX - a + 0.5 * (impactSpeedMps / tf) * u * u }
            if t >= tRest {
                let f = (1 - cos(Double.pi * (t - tRest) / backswingSec)) / 2
                return impactFaceX - restGapM + (restGapM - a) * f
            }
            return impactFaceX - restGapM
        }
        if dt <= 0 { return impactFaceX + impactSpeedMps * dt }
        let tStop = impactSpeedMps / followDecelMps2
        let tc = min(dt, tStop)
        return impactFaceX + impactSpeedMps * tc - 0.5 * followDecelMps2 * tc * tc
    }

    /// Luma if (x, y) on the putter top at time t, else nil.
    func luma(x: Double, y: Double, t: Double) -> Double? {
        if let arrive = arriveSec, t < arrive { return nil }
        let face = faceX(at: t)
        guard x <= face, x >= face - depthM, abs(y - centerY) <= lengthM / 2 else { return nil }
        if alignmentLineWidthM > 0, abs(y - centerY) <= alignmentLineWidthM / 2 { return alignmentLineLuma }
        return luma
    }
}
