import Foundation

/// 18 holes for one to four players on the same course (owner, Dec 21 2026). Each player has his
/// own `Round` (ball, strokes, putts); on each hole they putt out one after another, so the TV
/// only ever shows the ball of the player who's up. The best score on the last hole goes first on
/// the next (honors); a tie keeps the order it had.
public struct RoundGroup: Sendable {
    public static let maxPlayers = 4

    /// One round per player, in the order they were picked.
    public private(set) var rounds: [Round]
    /// Who plays this hole, first to last (indices into `rounds`).
    public private(set) var order: [Int]
    /// Position in `order` of the player who's up.
    public private(set) var turn = 0

    public init(course: Course, players: Int, gimmeM: Double = 0) {
        let n = min(Self.maxPlayers, max(1, players))
        var r = Round(course: course)
        r.gimmeM = gimmeM
        rounds = Array(repeating: r, count: n)
        order = Array(0..<n)
    }

    public var playerCount: Int { rounds.count }
    /// The player who's up (index into `rounds`).
    public var current: Int { order[turn] }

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

    /// Players still to finish this hole after the one who's up, in playing order.
    public var waiting: [Int] { order.dropFirst(turn + 1).filter { !rounds[$0].holeDone } }

    /// The player after this one, once his hole is done (nil when the hole is over for everyone).
    public var next: Int? { currentRound.holeDone ? order.first { !rounds[$0].holeDone } : nil }

    public mutating func setGimme(_ m: Double) {
        for i in rounds.indices { rounds[i].gimmeM = m }
    }

    /// Hands the green to the next player once the one who's up has finished the hole. False
    /// when there's no one left on this hole (or the one who's up hasn't finished).
    @discardableResult
    public mutating func nextTurn() -> Bool {
        guard currentRound.holeDone, let n = next, let t = order.firstIndex(of: n) else { return false }
        turn = t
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
        turn = 0
    }

    /// Each player's score to par over his finished holes and how many he's played, in seat order.
    public var standings: [(toPar: Int, played: Int)] {
        rounds.map { ($0.toPar, $0.scorecard.count) }
    }
}
