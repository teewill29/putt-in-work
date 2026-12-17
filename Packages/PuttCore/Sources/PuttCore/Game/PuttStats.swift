import Foundation

/// A player's putting broken down by distance (owner, Dec 2026: "average start line, average
/// leave on 10, 15, 20, 25, 30 feet…"), from every putt saved for him: rounds, practice or both,
/// over any stretch of time. Misses are measured where the ball stopped relative to the hole.
public struct PuttStats: Sendable {
    public enum Source: String, CaseIterable, Sendable {
        case all, rounds, practice
    }

    public struct Line: Sendable, Equatable {
        public var label: String
        public var loM: Double
        public var hiM: Double
        public var putts = 0
        public var makes = 0
        /// Holed or left inside 3 ft (a gimme-length second putt).
        public var insideThreeFt = 0
        /// Over putts that missed.
        public var misses = 0
        public var missesShort = 0
        public var missesLeft = 0
        public var leaveSumM = 0.0
        public var longSumM = 0.0
        public var leftSumM = 0.0
        /// Start line, left of the aim positive.
        public var startSumRad = 0.0
        public var startSqSumRad = 0.0
        public var strokesGained = 0.0

        public var makeRate: Double? { putts > 0 ? Double(makes) / Double(putts) : nil }
        public var insideThreeRate: Double? { putts > 0 ? Double(insideThreeFt) / Double(putts) : nil }
        /// Mean distance from the hole of the misses.
        public var averageLeaveM: Double? { misses > 0 ? leaveSumM / Double(misses) : nil }
        /// Mean long (+) or short (−) of the misses.
        public var averageLongM: Double? { misses > 0 ? longSumM / Double(misses) : nil }
        /// Mean left (+) or right (−) of the misses.
        public var averageLeftM: Double? { misses > 0 ? leftSumM / Double(misses) : nil }
        public var shortRate: Double? { misses > 0 ? Double(missesShort) / Double(misses) : nil }
        public var leftRate: Double? { misses > 0 ? Double(missesLeft) / Double(misses) : nil }
        public var averageStartRad: Double? { putts > 0 ? startSumRad / Double(putts) : nil }
        /// Spread of the start line (standard deviation).
        public var startSpreadRad: Double? {
            guard putts > 1 else { return nil }
            let m = startSumRad / Double(putts)
            return max(0, (startSqSumRad - Double(putts) * m * m) / Double(putts - 1)).squareRoot()
        }
        public var strokesGainedPerPutt: Double? { putts > 0 ? strokesGained / Double(putts) : nil }

        mutating func add(_ r: PuttRecord, baseline: PuttingBaseline) {
            putts += 1
            startSumRad += r.startLineRad
            startSqSumRad += r.startLineRad * r.startLineRad
            strokesGained += PuttStats.strokesGained(r, baseline: baseline)
            if r.holed {
                makes += 1
                insideThreeFt += 1
                return
            }
            if r.leaveM < Units.meters(fromFeet: 3) { insideThreeFt += 1 }
            misses += 1
            leaveSumM += r.leaveM
            let long = r.longM ?? 0, left = r.leftM ?? 0
            longSumM += long
            leftSumM += left
            if long < 0 { missesShort += 1 }
            if left > 0 { missesLeft += 1 }
        }
    }

    /// Distance bands, feet: 0–3, 3–6, 6–10, then every 5 ft to 30, 30–40, 40–60, 60+.
    public static let bandEdgesFt: [Double] = [0, 3, 6, 10, 15, 20, 25, 30, 40, 60]
    /// Slopes count as uphill or downhill beyond this rise or fall over the putt.
    public static let slopeRiseM = Units.meters(fromInches: 2)

    public let source: Source
    public let since: Date?
    /// Every putt counted.
    public let total: Line
    public let bands: [Line]
    public let uphill: Line
    public let downhill: Line
    public let level: Line

    public init(records: [PuttRecord], source: Source = .all, since: Date? = nil, baseline: PuttingBaseline = .pgaTour) {
        self.source = source
        self.since = since
        let use = records.filter { r in
            if r.mulligan == true { return false }
            if let s = since, r.time < s { return false }
            switch source {
            case .all: return r.mode != "read"
            case .rounds: return r.mode == "round"
            case .practice: return r.mode != "round" && r.mode != "read"
            }
        }
        var total = Line(label: "All putts", loM: 0, hiM: 1000)
        var bands: [Line] = []
        let edges = Self.bandEdgesFt
        for (k, lo) in edges.enumerated() {
            let hi = k + 1 < edges.count ? edges[k + 1] : nil
            bands.append(Line(label: hi.map { "\(Int(lo))–\(Int($0)) ft" } ?? "\(Int(lo))+ ft",
                              loM: Units.meters(fromFeet: lo), hiM: hi.map(Units.meters(fromFeet:)) ?? 1000))
        }
        var up = Line(label: "Uphill", loM: 0, hiM: 1000)
        var down = Line(label: "Downhill", loM: 0, hiM: 1000)
        var flat = Line(label: "Level", loM: 0, hiM: 1000)
        for r in use {
            total.add(r, baseline: baseline)
            if let i = bands.firstIndex(where: { r.distanceToHoleM >= $0.loM && r.distanceToHoleM < $0.hiM }) {
                bands[i].add(r, baseline: baseline)
            }
            let rise = r.riseM ?? 0
            if rise > Self.slopeRiseM { up.add(r, baseline: baseline) }
            else if rise < -Self.slopeRiseM { down.add(r, baseline: baseline) }
            else { flat.add(r, baseline: baseline) }
        }
        self.total = total
        self.bands = bands
        uphill = up
        downhill = down
        level = flat
    }

    /// One putt: expected putts before − expected after − 1 (a gimme counts one more stroke,
    /// off the green adds the penalty), as in `RoundSummary`.
    public static func strokesGained(_ r: PuttRecord, baseline: PuttingBaseline) -> Double {
        let before = baseline.expectedPutts(fromM: r.distanceToHoleM)
        let after: Double
        if r.holed { after = 0 }
        else if r.gimme == true { after = 1 }
        else { after = baseline.expectedPutts(fromM: r.leaveM) + (r.outOfBounds ? 1 : 0) }
        return before - after - 1
    }
}
