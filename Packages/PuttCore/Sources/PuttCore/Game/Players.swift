import Foundation

/// Someone who plays on the TV (owner, Dec 2026: him and his brother). Rounds and putts are saved
/// under the player who played them, so each one can track his own progress.
public struct Player: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

/// Everyone who plays, and who's playing now.
public struct PlayerRoster: Codable, Equatable, Sendable {
    public private(set) var players: [Player]
    public private(set) var currentID: UUID

    public static let maxNameLength = 16

    /// A roster always has someone playing: a new one starts with `first`.
    public init(first: Player) {
        players = [first]
        currentID = first.id
    }

    public var current: Player { players.first { $0.id == currentID } ?? players[0] }

    /// A name as it will be shown: trimmed, inner runs of spaces collapsed. Fails when empty, too
    /// long for the TV badge, or already taken (ignoring case).
    public func checkedName(_ raw: String, except id: UUID? = nil) -> Result<String, PuttError> {
        let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty else { return .failure(PuttError("Type a name.")) }
        guard name.count <= Self.maxNameLength else {
            return .failure(PuttError("Keep it to \(Self.maxNameLength) letters so it fits on the TV."))
        }
        if players.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) {
            return .failure(PuttError("There's already a player called \(name)."))
        }
        return .success(name)
    }

    @discardableResult
    public mutating func add(name raw: String, at date: Date = Date()) -> Result<Player, PuttError> {
        checkedName(raw).map { name in
            let p = Player(name: name, createdAt: date)
            players.append(p)
            return p
        }
    }

    @discardableResult
    public mutating func rename(_ id: UUID, to raw: String) -> Result<Player, PuttError> {
        guard let i = players.firstIndex(where: { $0.id == id }) else { return .failure(PuttError("No such player.")) }
        return checkedName(raw, except: id).map { name in
            players[i].name = name
            return players[i]
        }
    }

    /// Takes a player off the list (their saved rounds stay on disk). The last one can't go.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Result<Void, PuttError> {
        guard players.count > 1 else { return .failure(PuttError("Someone has to be left to play.")) }
        guard let i = players.firstIndex(where: { $0.id == id }) else { return .failure(PuttError("No such player.")) }
        players.remove(at: i)
        if currentID == id { currentID = players[min(i, players.count - 1)].id }
        return .success(())
    }

    /// Makes `id` the one playing; ignored when it isn't on the list.
    public mutating func select(_ id: UUID) {
        if players.contains(where: { $0.id == id }) { currentID = id }
    }
}

/// One round as saved for its player: the card, the settings and, once holes are finished, the
/// putting summary. Saved again after every finished hole, so a round left halfway still counts.
public struct RoundRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var playerID: UUID
    public var startedAt: Date
    public var updatedAt: Date
    public var course: String
    public var stimpFt: Double
    public var gimmeFt: Double
    /// Every hole of the course; `strokes` is nil on holes not played.
    public var holes: [Scorecard.Hole]
    public var finished: Bool
    public var summary: RoundSummary?

    public init(id: UUID = UUID(), playerID: UUID, startedAt: Date, updatedAt: Date, course: String, stimpFt: Double,
                gimmeFt: Double, holes: [Scorecard.Hole], finished: Bool, summary: RoundSummary?) {
        self.id = id
        self.playerID = playerID
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.course = course
        self.stimpFt = stimpFt
        self.gimmeFt = gimmeFt
        self.holes = holes
        self.finished = finished
        self.summary = summary
    }

    /// The round as it stands. `distancesM` as for `Scorecard`.
    public init(round r: Round, distancesM: [Double], id: UUID, playerID: UUID, startedAt: Date, at now: Date = Date()) {
        let card = Scorecard(round: r, distancesM: distancesM)
        let done = !r.scorecard.isEmpty
        self.init(id: id, playerID: playerID, startedAt: startedAt, updatedAt: now, course: r.course.name,
                  stimpFt: r.green.stimpFt, gimmeFt: Units.feet(fromMeters: r.gimmeM), holes: card.holes,
                  finished: r.isFinished, summary: done ? RoundSummary(round: r) : nil)
    }

    /// Holes finished. Files from before players (summary only, no card) count the summary's.
    public var holesPlayed: Int {
        let n = holes.filter { $0.strokes != nil }.count
        return n > 0 ? n : (summary?.holes ?? 0)
    }

    public var strokes: Int {
        let done = holes.compactMap(\.strokes)
        return done.isEmpty ? (summary?.strokes ?? 0) : done.reduce(0, +)
    }

    /// Par of the finished holes.
    public var par: Int {
        let done = holes.filter { $0.strokes != nil }
        return done.isEmpty ? (summary?.par ?? 0) : done.reduce(0) { $0 + $1.par }
    }

    public var toPar: Int { strokes - par }
}

/// A player's progress over his saved rounds: how he scores and putts overall and lately.
public struct PlayerHistory: Sendable {
    /// Rounds with at least one finished hole, oldest first.
    public let rounds: [RoundRecord]
    /// "Lately" = this many most recent finished rounds.
    public let recentCount: Int

    public init(rounds: [RoundRecord], recentCount: Int = 5) {
        self.rounds = rounds.filter { $0.holesPlayed > 0 }.sorted { $0.startedAt < $1.startedAt }
        self.recentCount = recentCount
    }

    public var finished: [RoundRecord] { rounds.filter(\.finished) }
    public var recent: [RoundRecord] { Array(finished.suffix(recentCount)) }

    public var roundsFinished: Int { finished.count }
    public var holesPlayed: Int { rounds.reduce(0) { $0 + $1.holesPlayed } }

    /// Mean score to par of finished rounds.
    public func averageToPar(_ rs: [RoundRecord]) -> Double? {
        rs.isEmpty ? nil : Double(rs.reduce(0) { $0 + $1.toPar }) / Double(rs.count)
    }

    /// Putts per hole over every finished hole of `rs`.
    public func puttsPerHole(_ rs: [RoundRecord]) -> Double? {
        let holes = rs.reduce(0) { $0 + $1.holesPlayed }
        return holes > 0 ? Double(rs.reduce(0) { $0 + $1.strokes }) / Double(holes) : nil
    }

    /// Share of finished holes that took 3 strokes or more.
    public func threePuttRate(_ rs: [RoundRecord]) -> Double? {
        rate(rs) { $0.threePutts }
    }

    public func onePuttRate(_ rs: [RoundRecord]) -> Double? {
        rate(rs) { $0.onePutts }
    }

    private func rate(_ rs: [RoundRecord], _ count: (RoundSummary) -> Int) -> Double? {
        let s = rs.compactMap(\.summary)
        let holes = s.reduce(0) { $0 + $1.holes }
        return holes > 0 ? Double(s.reduce(0) { $0 + count($1) }) / Double(holes) : nil
    }

    /// Strokes gained per 18 holes (rounds of any length scale to 18).
    public func strokesGainedPer18(_ rs: [RoundRecord]) -> Double? {
        let s = rs.compactMap(\.summary)
        let holes = s.reduce(0) { $0 + $1.holes }
        return holes > 0 ? s.reduce(0) { $0 + $1.strokesGained } * 18 / Double(holes) : nil
    }

    /// Lowest finished round on each course (first one played wins a tie).
    public var bestByCourse: [(course: String, round: RoundRecord)] {
        var best: [String: RoundRecord] = [:]
        for r in finished where best[r.course].map({ r.toPar < $0.toPar }) ?? true { best[r.course] = r }
        return best.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Makes and strokes gained by distance, summed over `rs`.
    public func bands(_ rs: [RoundRecord]) -> [RoundSummary.Band] {
        var out: [RoundSummary.Band] = []
        for s in rs.compactMap(\.summary) {
            for b in s.bands {
                if let i = out.firstIndex(where: { $0.label == b.label }) {
                    out[i].attempts += b.attempts
                    out[i].makes += b.makes
                    out[i].strokesGained += b.strokesGained
                } else {
                    out.append(b)
                }
            }
        }
        return out.sorted { $0.loM < $1.loM }
    }

    /// Longest putt holed in any round.
    public var longestMadeM: Double? { rounds.compactMap { $0.summary?.longestMadeM }.max() }

    /// Score to par of the last `n` finished rounds, oldest first: the trend chart.
    public func trend(last n: Int) -> [RoundRecord] { Array(finished.suffix(n)) }
}
