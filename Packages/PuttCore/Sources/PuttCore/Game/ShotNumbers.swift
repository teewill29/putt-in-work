import Foundation

/// The numbers the TV shows for one putt (owner's reference: launch-monitor tiles), the same for a
/// round putt and a drill putt.
public struct ShotNumbers: Sendable, Equatable {
    public var ballSpeedMps: Double
    public var rollOutSpeedMps: Double
    public var startLineRad: Double
    /// Start to where it stopped (to the cup if holed).
    public var rolledM: Double
    /// Start to cup.
    public var distanceM: Double
    /// Past (+) or short of (−) the cup, along the start → cup line.
    public var longM: Double
    /// Left (+) or right (−) of the cup, across the line.
    public var leftM: Double
    public var leaveM: Double
    public var holed: Bool

    public init(green p: GreenPutt) {
        let rest = p.holed ? p.cup : p.roll.finalPosition
        let toCup = p.cup - p.from
        let u = toCup.length > 1e-9 ? toCup.normalized : Vec2(1, 0)
        let off = rest - p.cup
        ballSpeedMps = p.launchSpeedMps
        rollOutSpeedMps = p.rollOutSpeedMps
        startLineRad = p.startLineRad
        rolledM = (rest - p.from).length
        distanceM = toCup.length
        longM = off.dot(u)
        leftM = off.dot(Vec2(-u.y, u.x))
        leaveM = p.holed ? 0 : off.length
        holed = p.holed
    }

    public init(drill p: DrillPutt) {
        ballSpeedMps = p.launchSpeedMps
        rollOutSpeedMps = p.rollOutSpeedMps
        startLineRad = p.startLineRad
        rolledM = p.rolledM
        distanceM = p.targetM
        longM = p.longM
        leftM = p.leftM
        leaveM = p.leaveM
        holed = p.holed
    }
}

/// Mean and spread (population standard deviation) of a set of numbers.
public struct MeanSpread: Sendable, Equatable {
    public var mean: Double
    public var spread: Double
    public var count: Int

    public init?(_ xs: [Double]) {
        guard !xs.isEmpty else { return nil }
        let n = Double(xs.count)
        let m = xs.reduce(0, +) / n
        let v = xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / n
        mean = m
        spread = v.squareRoot()
        count = xs.count
    }
}
