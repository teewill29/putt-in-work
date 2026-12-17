import PuttCore
import SwiftUI

/// The games on the Games card (owner, Dec 16–17 2026).
enum GameKind: String, CaseIterable, Identifiable {
    case circles = "Circles"
    case aroundTheWorld = "Around the World"
    case ticTacToe = "Tic-tac-toe"
    case cupPong = "Cup pong"
    case darts = "Darts"
    case landGrab = "Land Grab"

    var id: String { rawValue }

    /// Saved in GameRecord.game and PuttRecord.mode.
    var key: String {
        switch self {
        case .circles: return "circles"
        case .aroundTheWorld: return "aroundtheworld"
        case .ticTacToe: return "tictactoe"
        case .cupPong: return "cuppong"
        case .darts: return "darts"
        case .landGrab: return "landgrab"
        }
    }

    var minPlayers: Int {
        switch self {
        case .ticTacToe, .cupPong, .landGrab: return 2
        default: return 1
        }
    }

    var maxPlayers: Int {
        switch self {
        case .circles, .aroundTheWorld: return 1
        case .ticTacToe, .cupPong, .landGrab: return 2
        case .darts: return DartsGame.maxPlayers
        }
    }

    /// Played at a distance the players choose (10–30 ft in 5 ft steps). Darts is fixed: bull at
    /// 20 ft, board 10–30 ft (owner, Dec 17 2026).
    var usesDistance: Bool { self == .ticTacToe || self == .cupPong || self == .landGrab }

    var blurb: String {
        switch self {
        case .circles: return "10 to 30 ft, three putts each. Points for the 1, 3 and 5 ft circles"
        case .aroundTheWorld: return "Six balls round the hole on a slope. Miss one and the ring starts over"
        case .ticTacToe: return "Stop it in a square to mark it. Three in a row wins"
        case .cupPong: return "Ten cups each, two putts a turn. Only a holed putt counts"
        case .darts: return "A 20 ft dartboard on the green, bull (the cup) at 20 ft. 301 or 501, three putts a turn"
        case .landGrab: return "Pick five squares each, then steal the ones touching yours"
        }
    }

    var symbol: String {
        switch self {
        case .circles: return "circle.circle"
        case .aroundTheWorld: return "globe.americas.fill"
        case .ticTacToe: return "number"
        case .cupPong: return "triangle.fill"
        case .darts: return "target"
        case .landGrab: return "square.grid.3x2.fill"
        }
    }

    var players: String {
        minPlayers == maxPlayers ? (minPlayers == 1 ? "1 player" : "\(minPlayers) players") : "\(minPlayers)–\(maxPlayers) players"
    }
}

/// The TV's game setup: the game, who's playing and its options. ↑/↓ row, ←/→ change, Return start.
struct GameSetup {
    enum Row: Equatable {
        case game
        case player(Int)
        case distance
        case squares
        case dartsStart
        case doubleOut
        case atwStart
        case atwMiss
        case atwGreen
        case landDeal
        case start
    }

    /// Anyone who isn't on the roster: plays, isn't saved.
    static let guestID = UUID(uuidString: "00000000-0000-0000-0000-00000000600D")!
    static let guest = Player(id: guestID, name: "Guest", createdAt: Date(timeIntervalSince1970: 0))

    var kind: GameKind = .circles
    /// Who's in each seat (seat 0 always someone); nil = empty seat.
    var seats: [UUID?] = [nil, nil, nil, nil]
    var distanceFt = GameDistance.defaultFt
    var squareFt = TicTacToe.defaultSquareFt
    var dartsStart = 301
    var doubleOut = false
    var atwStartRing = 0
    var atwBackToStart = false
    var atwSeed: UInt64 = 1
    var landDealRandom = false
    var row = 0

    var rows: [Row] {
        var r: [Row] = [.game]
        for i in 0..<kind.maxPlayers { r.append(.player(i)) }
        if kind.usesDistance { r.append(.distance) }
        switch kind {
        case .ticTacToe: r.append(.squares)
        case .darts: r += [.dartsStart, .doubleOut]
        case .aroundTheWorld: r += [.atwStart, .atwMiss, .atwGreen]
        case .landGrab: r += [.squares, .landDeal]
        default: break
        }
        r.append(.start)
        return r
    }

    var currentRow: Row { rows[min(max(0, row), rows.count - 1)] }
}

/// A game in progress. Value type: the mulligan keeps a copy from before the last putt.
struct GameState {
    var kind: GameKind
    var players: [Player]
    var distanceFt: Double
    var stimpFt: Double
    var circles: CirclesGame?
    var atw: AroundTheWorld?
    var ttt: TicTacToe?
    var pong: CupPong?
    var darts: DartsGame?
    var land: LandGrab?
    /// Land Grab while the squares are being picked: the highlighted square.
    var pickCursor = 0
    var aim: Vec2
    var headline = ""
    var headlineGood = true
    var startedAt = Date()
    var id = UUID()
    /// Session files of the saved players who've putted (their putts, Circles and Around the World only).
    var stores: [UUID: SessionStore] = [:]
    /// Whose session file the last putt went in (nil for the party games): the mulligan flags it.
    var lastLogged: UUID?

    static let practiceGreenID = "practice"

    /// The practice green is a static on the main-actor PlayController; every caller is on the main actor.
    @MainActor var green: Green { atw?.green ?? PlayController.practiceGreen }
    var greenID: String { atw.map { "atw-\($0.green.seed ?? 0)-\(stimpFt)" } ?? Self.practiceGreenID }

    var isOver: Bool {
        circles?.isFinished ?? atw?.isFinished ?? ttt?.isOver ?? pong?.isOver ?? darts?.isOver ?? land?.isOver ?? false
    }

    /// Index into `players` of whoever putts next.
    var turn: Int {
        if let g = ttt { return g.turn }
        if let g = pong { return g.turn }
        if let g = darts { return g.turn }
        if let g = land { return g.turn }
        return 0
    }

    var winner: Int? {
        if let g = ttt { return g.winner }
        if let g = pong { return g.winner }
        if let g = darts { return g.winner }
        if let g = land { return g.winner }
        return nil
    }

    var picking: Bool { land?.picking ?? false }

    /// Where the next putt is played from.
    var ballSpot: Vec2 { atw?.ballSpot ?? .zero }

    /// The hole (or the middle of the target) the camera looks toward.
    var cupSpot: Vec2 {
        if let g = circles { return Vec2(g.currentTargetM, 0) }
        if let g = atw { return g.cup }
        if let g = ttt { return Vec2(g.farM, 0) }
        if let g = pong { return Vec2(g.farM, 0) }
        if let g = darts { return g.board.center }
        if let g = land { return Vec2(g.farM, 0) }
        return Vec2(3, 0)
    }

    /// Holes a putt can drop in.
    var cups: [Vec2] {
        if let g = circles { return [Vec2(g.currentTargetM, 0)] }
        if let g = atw { return [g.cup] }
        if let g = pong { return g.liveCups.map(\.position) }
        if let g = darts { return [g.board.center] }
        return []
    }

    /// Where the aim marker starts for the next putt.
    var defaultAim: Vec2 {
        if let g = ttt { return g.center(of: 4) }
        if let g = pong {
            let live = g.liveCups.map(\.position)
            guard !live.isEmpty else { return Vec2(g.frontM, 0) }
            return live.reduce(Vec2.zero, +) / Double(live.count)
        }
        if let g = darts { return g.board.spot(20, ring: (g.board.trebleInnerM + g.board.trebleOuterM) / 2) }
        if let g = land {
            let targets = g.targets
            return targets.isEmpty ? Vec2(g.nearM + g.squareM, 0) : g.center(of: targets[targets.count / 2])
        }
        return cupSpot
    }

    /// ←/→ moves the aim this far across the line.
    var aimStepM: Double {
        if let g = ttt { return g.squareM / 4 }
        if let g = land { return g.squareM / 4 }
        if let g = pong { return g.spacingM / 4 }
        if darts != nil { return Units.meters(fromInches: 6) }
        return Cup.radiusM
    }

    /// Points the camera keeps in view: the target's far corners.
    var framePoints: [Vec2] {
        if let g = ttt { return [Vec2(g.nearM, 1.5 * g.squareM), Vec2(g.nearM, -1.5 * g.squareM), Vec2(g.farM, 1.5 * g.squareM), Vec2(g.farM, -1.5 * g.squareM)] }
        if let g = land { return [Vec2(g.nearM, 2.5 * g.squareM), Vec2(g.nearM, -2.5 * g.squareM), Vec2(g.farM, 2.5 * g.squareM), Vec2(g.farM, -2.5 * g.squareM)] }
        if let g = pong {
            let pos = g.positions
            let maxY = (pos.map { abs($0.y) }.max() ?? 0) + Cup.radiusM
            return [Vec2(g.frontM, maxY), Vec2(g.frontM, -maxY), Vec2(g.farM, maxY), Vec2(g.farM, -maxY)]
        }
        if let g = darts {
            let r = g.board.radiusM + 0.5
            let c = g.board.center
            return [c + Vec2(r, r), c + Vec2(r, -r), c + Vec2(-r, r), c + Vec2(-r, -r)]
        }
        if let g = circles {
            let r = Units.meters(fromFeet: 5)
            let c = Vec2(g.currentTargetM, 0)
            return [c + Vec2(r, 0), c + Vec2(0, r), c + Vec2(0, -r)]
        }
        return []
    }

    var playerName: String { players.indices.contains(turn) ? players[turn].name : "" }

    /// The distance the putt is from, for the session log.
    var targetDistanceM: Double { (cupSpot - ballSpot).length }
}

/// Colors for players 1–4 (X red, O blue in tic-tac-toe; cup rims; scoreboard).
enum GameColors {
    static let players: [Color] = [Color(red: 0.95, green: 0.28, blue: 0.25), Color(red: 0.25, green: 0.55, blue: 1.0),
                                   Color(red: 1.0, green: 0.78, blue: 0.2), Color(red: 0.35, green: 0.85, blue: 0.45)]
    static let ns: [NSColor] = [NSColor(calibratedRed: 0.95, green: 0.28, blue: 0.25, alpha: 1),
                                NSColor(calibratedRed: 0.25, green: 0.55, blue: 1.0, alpha: 1),
                                NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.2, alpha: 1),
                                NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.45, alpha: 1)]

    static func color(_ i: Int) -> Color { players[((i % players.count) + players.count) % players.count] }
    static func nsColor(_ i: Int) -> NSColor { ns[((i % ns.count) + ns.count) % ns.count] }
}
