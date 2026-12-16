import Foundation

/// Read trainer (SPEC.md "Read trainer"): the TV shows a putt the way a sim does (distance,
/// inches up or down); the golfer dials a feel distance and an aim; the app shows the right read.
/// If he putts it, the miss splits into read error (his feel vs. the right feel) and stroke error
/// (his putt vs. his feel).
public struct ReadQuiz: Sendable {
    public struct Putt: Sendable {
        public var green: Green
        public var ball: Vec2
        public var cup: Vec2
        public var read: PuttRead
        /// e.g. "Ridge 7".
        public var label: String
    }

    public struct Answer: Codable, Equatable, Sendable {
        public var distanceM: Double
        public var riseM: Double
        public var stimpFt: Double
        public var rightFeelM: Double
        public var rightAimM: Double
        /// The golfer's read.
        public var feelM: Double
        public var aimM: Double
        /// When he putted it: how far that stroke rolls on flat ground at this stimp.
        public var strokeFeelM: Double?
        public var holed: Bool?

        public init(putt: Putt, feelM: Double, aimM: Double, strokeFeelM: Double? = nil, holed: Bool? = nil) {
            distanceM = putt.read.distanceM
            riseM = putt.read.riseM
            stimpFt = putt.green.stimpFt
            rightFeelM = putt.read.feelM
            rightAimM = putt.read.aimOffsetM
            self.feelM = feelM
            self.aimM = aimM
            self.strokeFeelM = strokeFeelM
            self.holed = holed
        }

        /// Positive = read it to play longer than it does.
        public var feelErrorM: Double { feelM - rightFeelM }
        /// Positive = aimed left of the right line.
        public var aimErrorM: Double { aimM - rightAimM }
        /// Positive = hit it longer than he read it.
        public var strokeErrorM: Double? { strokeFeelM.map { $0 - feelM } }
    }

    public private(set) var answers: [Answer] = []
    public init() {}

    public mutating func record(_ a: Answer) { answers.append(a) }

    public var meanAbsFeelErrorM: Double? { Self.meanAbs(answers.map(\.feelErrorM)) }
    public var meanAbsAimErrorM: Double? { Self.meanAbs(answers.map(\.aimErrorM)) }
    public var meanAbsStrokeErrorM: Double? { Self.meanAbs(answers.compactMap(\.strokeErrorM)) }
    /// Average signed feel error: does he read putts long or short?
    public var meanFeelErrorM: Double? { answers.isEmpty ? nil : answers.map(\.feelErrorM).reduce(0, +) / Double(answers.count) }

    static func meanAbs(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.map(abs).reduce(0, +) / Double(xs.count) }

    /// Sideways offset, at the cup's distance, of the line from the ball through `aimPoint`. Positive = left.
    public static func aimOffsetM(ball: Vec2, cup: Vec2, aimPoint: Vec2) -> Double {
        let toCup = cup - ball, toAim = aimPoint - ball
        guard toCup.length > 1e-6, toAim.length > 1e-6 else { return 0 }
        let a = atan2(toCup.x * toAim.y - toCup.y * toAim.x, toCup.dot(toAim))
        return toCup.length * tan(max(-1.2, min(1.2, a)))
    }

    /// A random read: a cup on one of the course greens and a ball 6–35 ft away, solved.
    /// Slow (hundreds of trial rolls): call it off the main thread.
    public static func pick(from courses: [Course], stimpFt: Double, bandM: ClosedRange<Double> =
                            Units.meters(fromFeet: 6)...Units.meters(fromFeet: 35), rng: inout SplitMix64) -> Putt? {
        guard !courses.isEmpty else { return nil }
        for _ in 0..<12 {
            let course = courses[Int(rng.next() % UInt64(courses.count))]
            guard !course.holes.isEmpty else { continue }
            let holeIndex = Int(rng.next() % UInt64(course.holes.count))
            var green = course.green(for: course.holes[holeIndex])
            green.stimpFt = stimpFt
            guard !green.cups.isEmpty else { continue }
            let cup = green.cups[Int(rng.next() % UInt64(green.cups.count))]
            guard let ball = GreenGenerator.startSpot(on: green, cup: cup, bandM: bandM, rng: &rng),
                  let read = ReadSolver.solve(green: green, ball: ball, cup: cup) else { continue }
            return Putt(green: green, ball: ball, cup: cup, read: read, label: "\(course.name) \(holeIndex + 1)")
        }
        return nil
    }
}
