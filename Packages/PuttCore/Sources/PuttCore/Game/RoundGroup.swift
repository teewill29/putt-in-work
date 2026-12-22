import Foundation

/// 18 holes for one to four players on the same course (owner, Dec 21 2026). Each player has his
/// own `Round` (ball, strokes, putts). On each hole everyone first putts from the start in the
/// order of honors: the lowest score on the last hole goes first, like the tee box, and a tie
/// keeps the order they had (the previous honors-holder stays ahead). After that the ball farthest
/// from the cup is played next, whoever's it is, until everyone has holed out or picked up.
public struct RoundGroup: Sendable {
    public static let maxPlayers = 4

    /// One round per player, in the order they were picked.
    public private(set) var rounds: [Round]
    /// Honors for this hole: who putts first from the start, first to last (indices into `rounds`).
    public private(set) var order: [Int]
    /// The player who's up (index into `rounds`).
    public private(set) var current: Int

    public init(course: Course, players: Int, gimmeM: Double = 0) {
        let n = min(Self.maxPlayers, max(1, players))
        var r = Round(course: course)
        r.gimmeM = gimmeM
        rounds = Array(repeating: r, count: n)
        order = Array(0..<n)
        current = 0
    }

    public var playerCount: Int { rounds.count }
    /// The round of the player who's up.
    public var currentRound: Round {
        get { rounds[current] }
        set { rounds[current] = newValue }
    }

    public var holeIndex: Int { rounds[0].holeIndex }
    public var course: Course { rounds[0].course }

    /// Everyone has finished the hole.
    public var holeDone: Bool { rounds.allSatisfy(\.holeDone) }
    public var isFinished: Bool { rounds.allSatisfy(\.isFinished) }

    /// Who should putt now: anyone yet to hit his first putt on this hole, in honors order; then
    /// the ball farthest from the cup (a tie goes to the one earlier in honors). Nil when everyone
    /// has finished the hole. It can be the player who just putted, if he's still away.
    public var nextUp: Int? {
        let open = order.filter { !rounds[$0].holeDone }
        if let first = open.first(where: { (rounds[$0].strokes.last ?? 0) == 0 }) { return first }
        var best: Int?
        for i in open where best.map({ rounds[i].distanceToCupM > rounds[$0].distanceToCupM + 1e-9 }) ?? true { best = i }
        return best
    }

    public mutating func setGimme(_ m: Double) {
        for i in rounds.indices { rounds[i].gimmeM = m }
    }

    /// Gives the green to whoever should putt now (`nextUp`). True when that's someone else.
    @discardableResult
    public mutating func advance() -> Bool {
        guard let n = nextUp, n != current else { return false }
        current = n
        return true
    }

    /// Everyone to the next hole; anyone who hadn't finished this one is scored as picked up.
    /// The order for the new hole is by this hole's score, best first (ties keep their order).
    public mutating func nextHole() {
        guard holeIndex + 1 < course.holes.count else { return }
        let h = holeIndex
        let score: [Int] = rounds.map { $0.holeDone ? $0.strokes[h] : $0.maxStrokes }
        let newOrder = order.enumerated().sorted { a, b in
            let sa = score[a.element], sb = score[b.element]
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map(\.element)
        for i in rounds.indices { rounds[i].nextHole() }
        order = newOrder
        current = newOrder[0]
    }

    /// Where the other players' balls lie on this hole (marked while someone else putts): those
    /// who have putted and not finished, not the player who's up.
    public var otherBalls: [(player: Int, at: Vec2)] {
        rounds.indices.filter { $0 != current && !rounds[$0].holeDone && (rounds[$0].strokes.last ?? 0) > 0 }
            .map { ($0, rounds[$0].ball) }
    }

    /// Each player's score to par over his finished holes and how many he's played, in seat order.
    public var standings: [(toPar: Int, played: Int)] {
        rounds.map { ($0.toPar, $0.scorecard.count) }
    }
}
