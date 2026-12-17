import Foundation

/// Expected putts to hole out from a distance (SPEC.md "18 holes": strokes gained).
public struct PuttingBaseline: Sendable {
    public let name: String
    public let source: String
    /// (feet, expected putts), increasing feet.
    public let table: [(feet: Double, putts: Double)]

    /// Expected putts from `d` meters: linear between table rows, at least 1 for a ball not in
    /// the hole, extended past the last row along the last row's slope.
    public func expectedPutts(fromM d: Double) -> Double {
        let ft = Units.feet(fromMeters: d)
        guard let first = table.first, let last = table.last else { return 1 }
        if ft <= first.feet { return max(1, first.putts) }
        if ft >= last.feet {
            let prev = table[table.count - 2]
            return last.putts + (ft - last.feet) * (last.putts - prev.putts) / (last.feet - prev.feet)
        }
        let i = table.firstIndex { $0.feet >= ft }!
        let a = table[i - 1], b = table[i]
        return a.putts + (b.putts - a.putts) * (ft - a.feet) / (b.feet - a.feet)
    }

    /// PGA Tour putting, as published in Mark Broadie, *Every Shot Counts* (2014), putting baseline table.
    public static let pgaTour = PuttingBaseline(
        name: "PGA Tour",
        source: "Mark Broadie, Every Shot Counts (2014), PGA Tour putting baseline",
        table: [(1, 1.00), (2, 1.01), (3, 1.04), (4, 1.13), (5, 1.23), (6, 1.34), (7, 1.42), (8, 1.50), (9, 1.56),
                (10, 1.61), (15, 1.78), (20, 1.87), (30, 1.98), (40, 2.06), (50, 2.14), (60, 2.21), (90, 2.40)])
}

/// A round's putting numbers (SPEC.md "18 holes": strokes gained at the end of a round).
public struct RoundSummary: Sendable, Codable, Equatable {
    public struct Band: Sendable, Equatable, Codable {
        public var label: String
        public var loM: Double
        public var hiM: Double
        public var attempts = 0
        public var makes = 0
        public var strokesGained = 0.0
        public var makeRate: Double? { attempts > 0 ? Double(makes) / Double(attempts) : nil }
    }

    public var baselineName: String
    public var holes: Int
    public var strokes: Int
    public var par: Int
    /// Σ over finished holes of expected putts from the first putt − strokes taken.
    public var strokesGained: Double
    public var onePutts: Int
    /// Holes that took three strokes or more.
    public var threePutts: Int
    /// Mean distance first putts finished from the cup (holed ones count as 0).
    public var firstPuttLeaveM: Double?
    /// Putts holed on finished holes (gimme tap-ins are not putts and don't count).
    public var puttsMade: Int
    /// Σ of the start distances of the putts that were holed.
    public var madeDistanceM: Double
    /// Longest holed putt; nil when nothing went in.
    public var longestMadeM: Double?
    public var bands: [Band]

    public static let bandEdgesFt: [Double] = [0, 5, 10, 20, 40]

    public init(round r: Round, baseline: PuttingBaseline = .pgaTour) {
        baselineName = baseline.name
        let card = r.scorecard
        holes = card.count
        strokes = card.reduce(0) { $0 + $1.strokes }
        par = card.reduce(0) { $0 + $1.par }
        onePutts = card.filter { $0.strokes == 1 }.count
        threePutts = card.filter { $0.strokes >= 3 }.count
        var sg = 0.0
        for (i, h) in card.enumerated() {
            let hole = r.course.holes[i]
            let cup = r.putts.first { $0.holeIndex == i }?.cup ?? hole.start
            sg += baseline.expectedPutts(fromM: (hole.start - cup).length) - Double(h.strokes)
        }
        strokesGained = sg
        let finished = r.putts.filter { $0.holeIndex < card.count }
        var firsts: [Double] = []
        var seen = Set<Int>()
        for p in finished where !seen.contains(p.holeIndex) {
            seen.insert(p.holeIndex)
            firsts.append(p.leaveM)
        }
        firstPuttLeaveM = firsts.isEmpty ? nil : firsts.reduce(0, +) / Double(firsts.count)
        let made = finished.filter(\.holed).map { ($0.from - $0.cup).length }
        puttsMade = made.count
        madeDistanceM = made.reduce(0, +)
        longestMadeM = made.max()
        let edges = Self.bandEdgesFt.map(Units.meters(fromFeet:))
        var bands: [Band] = []
        for (k, lo) in edges.enumerated() {
            let hi = k + 1 < edges.count ? edges[k + 1] : 1000  // finite, so it encodes as JSON
            let loFt = Int(Self.bandEdgesFt[k])
            let label = k + 1 < edges.count ? "\(loFt)–\(Int(Self.bandEdgesFt[k + 1])) ft" : "\(loFt)+ ft"
            bands.append(Band(label: label, loM: lo, hiM: hi))
        }
        for p in finished {
            let d = (p.from - p.cup).length
            guard let k = bands.firstIndex(where: { d >= $0.loM && d < $0.hiM }) else { continue }
            bands[k].attempts += 1
            if p.holed { bands[k].makes += 1 }
            bands[k].strokesGained += Self.strokesGained(p, baseline: baseline)
        }
        self.bands = bands
    }

    /// One putt: expected putts before − expected after − 1. A gimme's tap-in counts as one
    /// stroke after; off the green adds the penalty stroke.
    public static func strokesGained(_ p: GreenPutt, baseline: PuttingBaseline) -> Double {
        let before = baseline.expectedPutts(fromM: (p.from - p.cup).length)
        let after: Double
        if p.holed { after = 0 }
        else if p.gimme { after = 1 }
        else { after = baseline.expectedPutts(fromM: p.leaveM) + (p.outOfBounds ? 1 : 0) }
        return before - after - 1
    }
}
