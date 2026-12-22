import PuttCore
import SwiftUI

/// One player in a round: who, where his round is saved and where his putts go.
struct RoundSeat {
    var player: Player
    var recordID = UUID()
    /// His session file for the round's putts; nil for a guest (not saved).
    var store: SessionStore?
    /// Where the round's putts start in that file, so quitting can take them out.
    var puttsFrom = 0
}

/// 18 holes with more than one player (owner, Dec 21 2026): up to four, picked on course select,
/// each with his own putter, card and saved round. Everyone putts first from the start in honors
/// order, then the ball farthest from the cup goes (owner, Dec 22 2026).
extension PlayController {
    // MARK: Who's up

    /// The player who's up in the round being played (nil outside a round).
    var activeSeat: RoundSeat? {
        guard modeChoice.isRound, game == nil, putterCheck == nil, !profileOpen, let g = group,
              roundSeats.indices.contains(g.current) else { return nil }
        return roundSeats[g.current]
    }

    /// Whoever's putting: the player who's up in a round, else the one playing.
    var activePlayerID: UUID { activeSeat?.player.id ?? roster.currentID }

    /// Where this putt is saved: the session file of the player who's up (nil for a guest).
    var roundLogStore: SessionStore? {
        guard let g = group, roundSeats.indices.contains(g.current) else { return store }
        return roundSeats[g.current].store
    }

    /// The name on the hole badge: the player who's up (the one playing before the round starts).
    var roundPlayerName: String {
        if let g = group, roundSeats.indices.contains(g.current) { return roundSeats[g.current].player.name }
        return roster.current.name
    }

    func seatName(_ i: Int) -> String { roundSeats.indices.contains(i) ? roundSeats[i].player.name : "Player \(i + 1)" }

    /// "Tyler −1 thru 3 · Ryan +2 thru 3" (nil for one player).
    var standingsText: String? {
        guard let g = group, g.playerCount > 1 else { return nil }
        return g.standings.enumerated().map { i, s in
            seatName(i) + " " + (s.played > 0 ? ScorecardView.toParText(s.toPar) : "–")
        }.joined(separator: " · ")
    }

    // MARK: Starting and moving on

    /// The round starts: each player gets his saved round and session file, the first one is up.
    func beginRound(_ g: RoundGroup, players: [Player]) {
        roundStartedAt = Date()
        roundSeats = players.map { p in
            var seat = RoundSeat(player: p)
            if p.id == GameSetup.guestID {
                seat.store = nil
            } else if p.id == roster.currentID {
                seat.store = store
            } else {
                seat.store = SessionStore(folder: PlayerStore.sessions(p.id))
            }
            seat.store?.putterName = rack.putter(for: p.id).name
            seat.puttsFrom = seat.store?.records.count ?? 0
            return seat
        }
        group = g
        tvLog("round started: " + players.map(\.name).joined(separator: ", "))
        applyPutter()
        turnNote = g.playerCount > 1 ? "\(roundPlayerName), you're first" : nil
        showCurrent()
    }

    /// After a putt in a group: " · Ryan away" when someone else putts next, " · still away" when
    /// the same player does, "" otherwise.
    var groupNextText: String {
        guard let g = group, g.playerCount > 1, let n = g.nextUp else { return "" }
        return n == g.current ? " · still away" : " · \(seatName(n)) " + ((g.rounds[n].strokes.last ?? 0) == 0 ? "up" : "away")
    }

    /// The green goes to whoever putts next: the next in honors for his first putt, then the ball
    /// farthest from the cup. His ball is where it lies; the others' stay marked on the green.
    func nextTurn() {
        guard var g = group, g.advance() else { return }
        group = g
        lastGreenPutt = nil
        lastGreenHeadline = ""
        numbersOpen = false
        applyPutter()
        tvLog("next up on hole \(g.holeIndex + 1): \(roundPlayerName)")
        let first = (g.currentRound.strokes.last ?? 0) == 0
        turnNote = "\(roundPlayerName), " + (first ? "you're up" : "you're away")
        showCurrent()
    }

    // MARK: Course select: who's playing

    /// Seat 0 always someone on the roster (or a guest); nobody twice; players removed since drop out.
    func fixLineup() {
        var seen = Set<UUID>()
        var l = roundLineup
        for i in l.indices {
            guard let id = l[i] else { continue }
            let known = id == GameSetup.guestID || roster.players.contains { $0.id == id }
            if !known || (id != GameSetup.guestID && seen.contains(id)) { l[i] = nil }
            if let id = l[i] { seen.insert(id) }
        }
        if l[0] == nil { l[0] = roster.currentID }
        roundLineup = l
    }

    /// The players for the round, in seat order (empty seats skipped).
    var lineupPlayers: [Player] {
        roundLineup.enumerated().compactMap { i, id in playerFor(id, seat: i) }
    }

    /// Click on a seat, or 1–4 on course select: that seat's next choice (roster players not in
    /// another seat, a guest, and for seats 2–4 empty).
    func cycleSeat(_ seat: Int) {
        guard selecting, roundLineup.indices.contains(seat), preparing == nil else { return }
        fixLineup()
        let taken = Set(roundLineup.enumerated().filter { $0.offset != seat }.compactMap { $0.element })
        var options: [UUID?] = roster.players.map(\.id).filter { !taken.contains($0) }
        options.append(GameSetup.guestID)
        if seat > 0 { options.append(nil) }
        let i = options.firstIndex { $0 == roundLineup[seat] } ?? -1
        roundLineup[seat] = options[(i + 1) % options.count]
        // No gaps: an emptied seat pulls the ones after it up.
        let filled = roundLineup.compactMap { $0 }
        roundLineup = (0..<RoundGroup.maxPlayers).map { $0 < filled.count ? filled[$0] : nil }
    }

    /// Seat names for course select (nil = empty).
    var lineupNames: [String?] {
        roundLineup.enumerated().map { i, id in playerFor(id, seat: i)?.name }
    }

    // MARK: The card with everyone

    /// Every player's card, in seat order (empty for one player).
    var groupCards: [(name: String, card: Scorecard)] {
        guard let g = group, g.playerCount > 1 else { return [] }
        return g.rounds.enumerated().map { i, r in (name: seatName(i), card: Scorecard(round: r, distancesM: holeDistancesM)) }
    }
}
