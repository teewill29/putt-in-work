import Foundation

/// How the drill picks the next target distance (SPEC.md "Distance drill").
public enum DrillTargetMode: Equatable, Sendable, Codable {
    /// The same distance every putt.
    case fixed(distanceM: Double)
    /// Up the ladder one rung per putt, then back to the first rung.
    case ladder(distancesM: [Double])
    /// A new random distance each putt, uniform in the range.
    case random(minM: Double, maxM: Double)

    /// Earn the next rung (SPEC.md "Ladder"): a putt inside the zone (holed, or a leave within
    /// max(1 ft, 10 % of the distance)) moves up; a miss repeats the rung.
    case climb(distancesM: [Double])

    /// 3, 6, 9 … 30 ft, earning each rung.
    public static let climbLadder = DrillTargetMode.climb(distancesM: stride(from: 3.0, through: 30.0, by: 3.0).map(Units.meters(fromFeet:)))

    /// 3, 6, 9 … 30 ft.
    public static let standardLadder = DrillTargetMode.ladder(distancesM: stride(from: 3.0, through: 30.0, by: 3.0).map(Units.meters(fromFeet:)))
}

/// One putt played on the virtual green.
public struct DrillPutt: Sendable {
    public var targetM: Double
    /// Roll-out speed from the camera (what decides the distance), m/s.
    public var rollOutSpeedMps: Double
    /// Launch speed off the face (shown, not simulated), m/s.
    public var launchSpeedMps: Double
    /// Start line relative to the aim (straight at the hole), radians, positive = left.
    public var startLineRad: Double
    /// The simulated roll, from the start spot (origin) toward the hole at (targetM, 0).
    public var roll: RollResult
    public var holed: Bool { roll.outcome == .holed }
    /// Where it stopped, green frame (x toward the hole, y left).
    public var restPosition: Vec2 { holed ? Vec2(targetM, 0) : roll.finalPosition }
    /// Distance rolled from the start spot (straight line).
    public var rolledM: Double { restPosition.length }
    /// Long (+) or short (−) of the hole, along the target line.
    public var longM: Double { holed ? 0 : restPosition.x - targetM }
    /// Left (+) or right (−) of the target line at rest.
    public var leftM: Double { holed ? 0 : restPosition.y }
    /// Distance from the rest spot to the hole: what's left to putt.
    public var leaveM: Double { holed ? 0 : (restPosition - Vec2(targetM, 0)).length }
}

/// Session numbers (SPEC.md: average leave, % inside 3 ft, speed consistency, start line dispersion).
public struct DrillStats: Equatable, Sendable {
    public var count: Int
    public var holed: Int
    public var averageLeaveM: Double
    /// Fraction of putts that finished within 3 ft of the hole (holed counts).
    public var insideThreeFeet: Double
    /// Mean long (+) / short (−) error along the line.
    public var meanLongM: Double
    /// Standard deviation of the long/short error: speed consistency.
    public var longSpreadM: Double
    /// Standard deviation of the start line: direction consistency.
    public var startLineSpreadRad: Double
}

/// The Phase 1 distance drill on a flat green: the camera's putt is replayed on a green of the
/// chosen speed with the hole at the target distance.
///
/// Distance: the camera's roll-out speed (the roll traced back to the address, TRACKING.md
/// section 7) on the green's rolling resistance. The skid is already out of that number, so the
/// putt rolls as far on the virtual green as the same putt would on a real green of that stimp
/// (assuming it skids alike on both; SPEC.md "Carpet validation mode", Scope).
public struct DistanceDrill: Sendable {
    public var mode: DrillTargetMode {
        didSet { if mode != oldValue { rung = 0; climbPutts = 0; currentTargetM = firstTarget() } }
    }
    public var stimpFt: Double
    public private(set) var currentTargetM: Double
    public private(set) var putts: [DrillPutt] = []
    /// Climb mode: putts used on this climb, and the score of the last finished climb.
    public private(set) var climbPutts = 0
    public private(set) var lastClimbScore: Int?
    /// Climb mode: the rung being played (0-based) and how many there are.
    public var climbRung: (index: Int, count: Int)? {
        if case .climb(let ds) = mode { return (rung, ds.count) }
        return nil
    }
    private var rung = 0
    private var rng: SplitMix64
    private let simulator = RollSimulator(sampleIntervalSec: 1.0 / 120.0, maxDurationSec: 20)

    public init(mode: DrillTargetMode = .fixed(distanceM: Units.meters(fromFeet: 10)), stimpFt: Double = 10, seed: UInt64 = 1) {
        self.mode = mode
        self.stimpFt = stimpFt
        rng = SplitMix64(seed: seed)
        currentTargetM = 0
        currentTargetM = firstTarget()
    }

    public var surface: FlatSurface { FlatSurface(stimpFt: stimpFt) }

    /// Plays a measured putt toward the current target, records it and moves to the next target.
    @discardableResult
    public mutating func play(_ m: ShotMeasurement) -> DrillPutt {
        let putt = simulate(rollOutSpeedMps: m.rollOutSpeedMps, launchSpeedMps: m.speedMps, startLineRad: m.directionRad,
                            targetM: currentTargetM)
        putts.append(putt)
        if case .climb(let ds) = mode {
            climbPutts += 1
            if Self.inClimbZone(putt) {
                if rung + 1 >= ds.count {
                    lastClimbScore = climbPutts
                    climbPutts = 0
                    rung = 0
                } else {
                    rung += 1
                }
            }
            currentTargetM = ds[rung]
            return putt
        }
        advance()
        return putt
    }

    /// The climb zone for a rung: max(1 ft, 10 % of the distance).
    public static func climbZoneM(forDistanceM d: Double) -> Double { max(Units.meters(fromFeet: 1), 0.1 * d) }

    public static func inClimbZone(_ p: DrillPutt) -> Bool { p.holed || p.leaveM <= climbZoneM(forDistanceM: p.targetM) }

    /// The roll for a putt on this green, without recording it.
    public func simulate(rollOutSpeedMps v: Double, launchSpeedMps: Double, startLineRad: Double, targetM: Double) -> DrillPutt {
        let roll = simulator.simulate(on: surface, from: .zero, launchSpeedMps: v, directionRad: startLineRad,
                                      cup: Vec2(targetM, 0))
        return DrillPutt(targetM: targetM, rollOutSpeedMps: v, launchSpeedMps: launchSpeedMps, startLineRad: startLineRad,
                         roll: roll)
    }

    /// Moves to the next target now (skip).
    public mutating func advance() {
        switch mode {
        case .fixed(let d):
            currentTargetM = d
        case .ladder(let ds):
            guard !ds.isEmpty else { return }
            rung = (rung + 1) % ds.count
            currentTargetM = ds[rung]
        case .climb(let ds):
            // Skipping restarts the climb.
            rung = 0
            climbPutts = 0
            currentTargetM = ds.first ?? currentTargetM
        case .random(let lo, let hi):
            currentTargetM = randomTarget(lo, hi)
        }
    }

    /// Fixed mode: changes the distance by `deltaM` (kept within 1–60 ft).
    public mutating func nudgeFixedTarget(byM deltaM: Double) {
        guard case .fixed(let d) = mode else { return }
        let lo = Units.meters(fromFeet: 1), hi = Units.meters(fromFeet: 60)
        mode = .fixed(distanceM: min(hi, max(lo, d + deltaM)))
    }

    public mutating func clearSession() {
        putts = []
        rung = 0
        climbPutts = 0
        currentTargetM = firstTarget()
    }

    public var stats: DrillStats? { Self.stats(putts) }

    public static func stats(_ putts: [DrillPutt]) -> DrillStats? {
        guard !putts.isEmpty else { return nil }
        let n = Double(putts.count)
        func sd(_ xs: [Double]) -> Double {
            guard xs.count >= 2 else { return 0 }
            let m = xs.reduce(0, +) / Double(xs.count)
            return (xs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(xs.count - 1)).squareRoot()
        }
        let three = Units.meters(fromFeet: 3)
        let longs = putts.map(\.longM)
        return DrillStats(count: putts.count, holed: putts.filter(\.holed).count,
                          averageLeaveM: putts.map(\.leaveM).reduce(0, +) / n,
                          insideThreeFeet: Double(putts.filter { $0.leaveM <= three }.count) / n,
                          meanLongM: longs.reduce(0, +) / n,
                          longSpreadM: sd(longs),
                          startLineSpreadRad: sd(putts.map(\.startLineRad)))
    }

    private mutating func firstTarget() -> Double {
        switch mode {
        case .fixed(let d): return d
        case .ladder(let ds), .climb(let ds): return ds.first ?? Units.meters(fromFeet: 10)
        case .random(let lo, let hi): return randomTarget(lo, hi)
        }
    }

    /// Whole feet, never the same as the last target twice running when the range allows.
    private mutating func randomTarget(_ lo: Double, _ hi: Double) -> Double {
        let loFt = Int(Units.feet(fromMeters: min(lo, hi)).rounded(.up))
        let hiFt = max(loFt, Int(Units.feet(fromMeters: max(lo, hi)).rounded(.down)))
        var ft = loFt
        for _ in 0..<8 {
            ft = loFt + Int(rng.next() % UInt64(hiFt - loFt + 1))
            if Units.meters(fromFeet: Double(ft)) != currentTargetM || hiFt == loFt { break }
        }
        return Units.meters(fromFeet: Double(ft))
    }
}

/// Small seeded generator, so a drill (and its tests) can be replayed.
public struct SplitMix64: Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
