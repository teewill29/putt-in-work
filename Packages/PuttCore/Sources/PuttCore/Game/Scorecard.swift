import Foundation

/// The round's scorecard as the TV shows it (owner's reference, Dec 16 2026): par, first-putt
/// distance and score per hole, with front-nine, back-nine and total columns.
public struct Scorecard: Sendable, Equatable {
    /// How a hole's score is marked: circles under par, squares over.
    public enum Mark: Sendable, Equatable {
        case eagleOrBetter, birdie, par, bogey, doubleOrWorse

        public init(strokes: Int, par: Int) {
            switch strokes - par {
            case ...(-2): self = .eagleOrBetter
            case -1: self = .birdie
            case 0: self = .par
            case 1: self = .bogey
            default: self = .doubleOrWorse
            }
        }
    }

    public struct Hole: Sendable, Equatable, Codable {
        public var number: Int
        public var par: Int
        /// First putt, start to cup.
        public var distanceM: Double
        /// Strokes taken, nil until the hole is finished.
        public var strokes: Int?
        /// Finished with a gimme.
        public var gimme = false
        /// Picked up (max strokes, or skipped): scored as the pick-up count.
        public var pickedUp = false
        public var mark: Mark? { strokes.map { Mark(strokes: $0, par: par) } }
    }

    /// Totals over some holes: par of all of them, strokes over the finished ones (nil if none).
    public struct Total: Sendable, Equatable {
        public var par: Int
        public var distanceM: Double
        public var strokes: Int?
        public var played: Int
        /// Strokes − par over the finished holes.
        public var toPar: Int
    }

    public var holes: [Hole]
    /// 1-based hole being played (or just finished).
    public var currentHole: Int

    /// `distancesM[i]` is hole i's first-putt distance (`Course.firstPuttDistancesM()`, worked out once).
    public init(round r: Round, distancesM: [Double]) {
        let card = r.scorecard
        var holes: [Hole] = []
        for (i, h) in r.course.holes.enumerated() {
            var hole = Hole(number: i + 1, par: h.par, distanceM: i < distancesM.count ? distancesM[i] : 0)
            if i < card.count {
                hole.strokes = card[i].strokes
                let last = r.putts.last { $0.holeIndex == i }
                hole.gimme = last?.gimme ?? false
                hole.pickedUp = !(last?.holed ?? false) && !hole.gimme
            }
            holes.append(hole)
        }
        self.holes = holes
        currentHole = r.holeIndex + 1
    }

    public init(holes: [Hole], currentHole: Int) {
        self.holes = holes
        self.currentHole = currentHole
    }

    public static func total(_ hs: ArraySlice<Hole>) -> Total {
        let done = hs.filter { $0.strokes != nil }
        let strokes: Int = done.reduce(0) { $0 + ($1.strokes ?? 0) }
        let donePar: Int = done.reduce(0) { $0 + $1.par }
        return Total(par: hs.reduce(0) { $0 + $1.par }, distanceM: hs.reduce(0) { $0 + $1.distanceM },
                     strokes: done.isEmpty ? nil : strokes, played: done.count, toPar: strokes - donePar)
    }

    /// Holes 1–9.
    public var front: Total { Self.total(holes.prefix(9)) }
    /// Holes 10–18 (empty for a round of 9 or fewer).
    public var back: Total { Self.total(holes.dropFirst(9)) }
    public var total: Total { Self.total(holes[...]) }
}

extension Course {
    /// Each hole's first putt, start to cup. Builds any green not stored in the course, so call it off the main thread.
    public func firstPuttDistancesM() -> [Double] {
        holes.map { h in (green(for: h).cups[h.cupIndex] - h.start).length }
    }
}
