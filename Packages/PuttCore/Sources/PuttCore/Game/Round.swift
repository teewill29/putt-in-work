import Foundation

/// One hole of a course: which green, which cup, where the first putt starts (SPEC.md "18 holes").
public struct CourseHole: Equatable, Sendable, Codable {
    public var greenSeed: UInt64
    public var cupIndex: Int
    public var start: Vec2
    public var par: Int
    /// The green itself, for saved courses (loads instantly and never changes if the generator
    /// does). Nil: made from `greenSeed`.
    public var green: Green?

    public init(greenSeed: UInt64, cupIndex: Int, start: Vec2, par: Int, green: Green? = nil) {
        self.greenSeed = greenSeed
        self.cupIndex = cupIndex
        self.start = start
        self.par = par
        self.green = green
    }
}

public struct Course: Equatable, Sendable, Codable {
    public var name: String
    public var seed: UInt64
    public var stimpFt: Double
    public var holes: [CourseHole]

    /// First putts this long or longer are par 3, shorter ones par 2 (owner, Dec 16 2026).
    public static let parThreeFromM = Units.meters(fromFeet: 50)

    public static func par(forFirstPuttM d: Double) -> Int { d >= parThreeFromM - 1e-9 ? 3 : 2 }

    /// 18 generated greens; each first putt within `bandM` of the cup (default 8–70 ft).
    public static func generated(seed: UInt64, holes count: Int = 18, stimpFt: Double = 10,
                                 bandM: ClosedRange<Double> = Units.meters(fromFeet: 8)...Units.meters(fromFeet: 70)) -> Course {
        planned(seed: seed, bandsM: Array(repeating: bandM, count: count), stimpFt: stimpFt)
    }

    /// A course with each hole's first putt in its own range (`bandsM[i]` for hole i + 1): a
    /// course modelled on a real one's card (Texas Star: long putts on its par 3s, short on its par 5s).
    /// A hole whose green has no start spot in its range is left out.
    public static func planned(seed: UInt64, bandsM: [ClosedRange<Double>], stimpFt: Double = 10) -> Course {
        var rng = SplitMix64(seed: seed)
        var holes: [CourseHole] = []
        for bandM in bandsM {
            let gs = rng.next()
            let g = GreenGenerator.make(seed: gs, stimpFt: stimpFt)
            for _ in 0..<10 {
                let cup = Int(rng.next() % UInt64(g.cups.count))
                if let s = GreenGenerator.startSpot(on: g, cup: g.cups[cup], bandM: bandM, rng: &rng) {
                    // Keep the green just built, so playing the hole doesn't build it again.
                    holes.append(CourseHole(greenSeed: gs, cupIndex: cup, start: s,
                                            par: par(forFirstPuttM: (s - g.cups[cup]).length), green: g))
                    break
                }
            }
        }
        return Course(name: "Course \(seed % 100_000)", seed: seed, stimpFt: stimpFt, holes: holes)
    }

    public func green(for hole: CourseHole) -> Green {
        if var g = hole.green {
            g.stimpFt = stimpFt
            return g
        }
        return GreenGenerator.make(seed: hole.greenSeed, stimpFt: stimpFt)
    }

    /// The same course with every green stored in it: a saved course (SPEC.md "18 holes").
    public func savingGreens() -> Course {
        var c = self
        for i in c.holes.indices where c.holes[i].green == nil {
            c.holes[i].green = GreenGenerator.make(seed: c.holes[i].greenSeed, stimpFt: stimpFt)
        }
        return c
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    public static func decoded(_ data: Data) throws -> Course { try JSONDecoder().decode(Course.self, from: data) }
}

/// A putt played on a sloped green.
public struct GreenPutt: Sendable {
    public var from: Vec2
    public var cup: Vec2
    /// Direction the golfer aimed (green frame, radians).
    public var aimRad: Double
    /// Start line relative to the aim (from the camera), positive = left.
    public var startLineRad: Double
    public var rollOutSpeedMps: Double
    public var launchSpeedMps: Double
    public var roll: RollResult
    /// Came to rest past the fringe (more than `outOfBoundsM` outside the green, in the rough):
    /// one stroke penalty and replayed from where it was hit, like out of bounds off a tee.
    public var outOfBounds: Bool
    /// Where the next putt is played from (the rest spot, the same spot after OOB, or the cup).
    public var nextLie: Vec2
    /// Stopped inside the gimme circle: the hole is finished with one more stroke.
    public var gimme = false
    /// Which hole of the round (0-based).
    public var holeIndex = 0
    public var holed: Bool { roll.outcome == .holed }
    public var leaveM: Double { holed ? 0 : (nextLie - cup).length }
}

/// 18 holes, random spots (SPEC.md): the putt is played on the hole's green from where the ball
/// lies, the next one from where it stopped, until it's holed or picked up.
public struct Round: Sendable {
    public let course: Course
    public private(set) var holeIndex = 0
    public private(set) var green: Green
    public private(set) var ball: Vec2
    /// Where the golfer is aiming: a point on the green (default the cup).
    public var aimPoint: Vec2
    /// Strokes (with penalties) per hole played so far; the current hole's running count is last.
    public private(set) var strokes: [Int] = [0]
    public private(set) var holeDone = false
    public private(set) var putts: [GreenPutt] = []
    /// Strokes after which the ball is picked up (scored as this many).
    public var maxStrokes = 6
    /// Gimme circle radius (0 = none): a putt that stops this close is holed with one more stroke.
    public var gimmeM = 0.0
    /// The fringe's width (the collar drawn on the TV): past it is the rough, out of bounds
    /// (owner, after build 47; was 1.5 m and back to the edge).
    public static let outOfBoundsM = 0.9
    private let simulator = RollSimulator(sampleIntervalSec: 1.0 / 120.0, maxDurationSec: 30)

    public init(course: Course) {
        precondition(!course.holes.isEmpty)
        self.course = course
        let h = course.holes[0]
        green = course.green(for: h)
        ball = h.start
        aimPoint = green.cups[h.cupIndex]
    }

    public var hole: CourseHole { course.holes[holeIndex] }
    public var cup: Vec2 { green.cups[hole.cupIndex] }
    public var isFinished: Bool { holeDone && holeIndex == course.holes.count - 1 }
    public var aimRad: Double { let d = aimPoint - ball; return atan2(d.y, d.x) }
    public var distanceToCupM: Double { (cup - ball).length }
    /// Rise from the ball to the cup (positive = uphill).
    public var riseToCupM: Double { green.rise(from: ball, to: cup) }

    /// Aim offset at the cup, meters left (+) or right (−) of the cup, along the line across it.
    public var aimOffsetM: Double {
        let toCup = cup - ball
        let n = Vec2(-toCup.y, toCup.x).normalized
        return (aimPoint - cup).dot(n)
    }

    public mutating func moveAim(leftByM d: Double) {
        let toCup = cup - ball
        let n = Vec2(-toCup.y, toCup.x).normalized
        aimPoint = aimPoint + n * d
    }

    public mutating func resetAim() { aimPoint = cup }

    /// Plays a putt measured by the camera from the current lie.
    @discardableResult
    public mutating func play(_ m: ShotMeasurement) -> GreenPutt? {
        play(rollOutSpeedMps: m.rollOutSpeedMps, launchSpeedMps: m.speedMps, startLineRad: m.directionRad)
    }

    @discardableResult
    public mutating func play(rollOutSpeedMps v: Double, launchSpeedMps: Double, startLineRad: Double) -> GreenPutt? {
        guard !holeDone else { return nil }
        let aim = aimRad
        let roll = simulator.simulate(on: green, from: ball, launchSpeedMps: v, directionRad: aim + startLineRad, cup: cup)
        var lie = roll.outcome == .holed ? cup : roll.finalPosition
        var oob = false
        if roll.outcome != .holed, !green.contains(lie) {
            let edge = green.nearestEdgePoint(to: lie)
            if edge.distanceM > Self.outOfBoundsM {
                oob = true
                lie = ball  // stroke and distance: replay from the same spot
            }
        }
        let gimme = roll.outcome != .holed && !oob && gimmeM > 0 && (lie - cup).length <= gimmeM
        let putt = GreenPutt(from: ball, cup: cup, aimRad: aim, startLineRad: startLineRad, rollOutSpeedMps: v,
                             launchSpeedMps: launchSpeedMps, roll: roll, outOfBounds: oob, nextLie: lie, gimme: gimme,
                             holeIndex: holeIndex)
        putts.append(putt)
        strokes[strokes.count - 1] += 1 + (oob ? 1 : 0) + (gimme ? 1 : 0)
        ball = gimme ? cup : lie
        if putt.holed || gimme || strokes[strokes.count - 1] >= maxStrokes {
            strokes[strokes.count - 1] = min(strokes[strokes.count - 1], maxStrokes)
            holeDone = true
        }
        aimPoint = cup
        return putt
    }

    /// Gives up on this hole without moving on: scored as picked up (the pick-up count).
    public mutating func pickUp() {
        guard !holeDone else { return }
        strokes[strokes.count - 1] = maxStrokes
        holeDone = true
        aimPoint = cup
    }

    /// Moves to the next hole (after the current one is done, or to skip it: scored as picked up).
    public mutating func nextHole() {
        guard holeIndex + 1 < course.holes.count else { return }
        if !holeDone { strokes[strokes.count - 1] = maxStrokes }
        holeIndex += 1
        strokes.append(0)
        holeDone = false
        let h = course.holes[holeIndex]
        green = course.green(for: h)
        ball = h.start
        aimPoint = green.cups[h.cupIndex]
    }

    /// Strokes and par for the holes finished so far (and the current one when done).
    public var scorecard: [(hole: Int, par: Int, strokes: Int)] {
        let played = holeDone ? strokes.count : strokes.count - 1
        return (0..<played).map { (i: Int) in (i + 1, course.holes[i].par, strokes[i]) }
    }

    /// Total relative to par over finished holes.
    public var toPar: Int { scorecard.reduce(0) { $0 + $1.strokes - $1.par } }
}
