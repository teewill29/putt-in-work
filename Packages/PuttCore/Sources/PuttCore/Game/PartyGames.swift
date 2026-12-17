import Foundation

// Games on a flat practice green (owner, Dec 16 2026): Circles (one player), tic-tac-toe and
// cup pong (two players), darts (one to four). Pure rules here; the app rolls the ball with
// RollSimulator and hands each game where it stopped or which cup it dropped in.
//
// Frame: the ball starts at the origin, x toward the targets, y to the left (the green frame).

/// Where the far games put their targets: 10 to 30 ft in 5 ft steps (owner, Dec 16 2026).
public enum GameDistance {
    public static let choicesFt: [Double] = [10, 15, 20, 25, 30]
    public static let defaultFt = 10.0

    /// The next or previous choice, wrapping.
    public static func step(_ ft: Double, by d: Int) -> Double {
        let i = choicesFt.firstIndex { abs($0 - ft) < 0.01 } ?? 0
        let n = choicesFt.count
        return choicesFt[((i + d) % n + n) % n]
    }
}

// MARK: - Circles

/// Circles (owner, Dec 16 2026): stations at 10, 15, 20, 25 and 30 ft, three putts at each, and
/// rings of 1, 3 and 5 ft around the hole. Points by ring; strokes gained against the tour
/// baseline alongside, since a 3 footer left from 30 ft is worth more than one from 10.
public struct CirclesGame: Sendable {
    public static let ringRadiiFt: [Double] = [1, 3, 5]
    public static let defaultStationsFt: [Double] = [10, 15, 20, 25, 30]
    public static let puttsPerStation = 3
    /// Points for holed, inside 1 ft, inside 3 ft, inside 5 ft; nothing outside.
    public static let holedPoints = 5
    public static let ringPoints = [3, 2, 1]

    public struct Putt: Sendable, Equatable, Codable {
        public var targetM: Double
        public var holed: Bool
        public var leaveM: Double
        /// 0 = inside 1 ft, 1 = 3 ft, 2 = 5 ft; nil outside (or holed).
        public var ring: Int?
        public var points: Int
        public var strokesGained: Double
    }

    public let stationsM: [Double]
    public private(set) var putts: [Putt] = []
    public let baseline: PuttingBaseline

    public init(stationsFt: [Double] = defaultStationsFt, baseline: PuttingBaseline = .pgaTour) {
        stationsM = stationsFt.map(Units.meters(fromFeet:))
        self.baseline = baseline
    }

    public var totalPutts: Int { stationsM.count * Self.puttsPerStation }
    public var isFinished: Bool { putts.count >= totalPutts }
    /// 0-based station and putt within it for the next putt.
    public var station: Int { min(stationsM.count - 1, putts.count / Self.puttsPerStation) }
    public var puttInStation: Int { putts.count % Self.puttsPerStation }
    public var currentTargetM: Double { stationsM[station] }
    public var maxPoints: Int { totalPutts * Self.holedPoints }

    public var points: Int { putts.reduce(0) { $0 + $1.points } }
    public var strokesGained: Double { putts.reduce(0) { $0 + $1.strokesGained } }
    public var made: Int { putts.filter(\.holed).count }

    public static func ring(leaveM: Double) -> Int? {
        ringRadiiFt.firstIndex { leaveM <= Units.meters(fromFeet: $0) }
    }

    public static func points(holed: Bool, leaveM: Double) -> Int {
        if holed { return holedPoints }
        return ring(leaveM: leaveM).map { ringPoints[$0] } ?? 0
    }

    /// Strokes gained by one putt: expected putts from the start, less this one, less expected
    /// putts from where it stopped.
    public static func strokesGained(fromM d: Double, holed: Bool, leaveM: Double, baseline: PuttingBaseline) -> Double {
        baseline.expectedPutts(fromM: d) - 1 - (holed ? 0 : baseline.expectedPutts(fromM: leaveM))
    }

    /// Scores a putt at the current station. Ignored once the game is over.
    @discardableResult
    public mutating func record(holed: Bool, leaveM: Double) -> Putt? {
        guard !isFinished else { return nil }
        let d = currentTargetM
        let leave = holed ? 0 : max(0, leaveM)
        let p = Putt(targetM: d, holed: holed, leaveM: leave, ring: holed ? nil : Self.ring(leaveM: leave),
                     points: Self.points(holed: holed, leaveM: leave),
                     strokesGained: Self.strokesGained(fromM: d, holed: holed, leaveM: leave, baseline: baseline))
        putts.append(p)
        return p
    }

    /// Points and strokes gained per station so far.
    public var stationTotals: [(distanceM: Double, points: Int, strokesGained: Double, putts: Int)] {
        stationsM.indices.map { s in
            let ps = putts.enumerated().filter { $0.offset / Self.puttsPerStation == s }.map(\.element)
            return (stationsM[s], ps.reduce(0) { $0 + $1.points }, ps.reduce(0) { $0 + $1.strokesGained }, ps.count)
        }
    }
}

// MARK: - Tic-tac-toe

/// Tic-tac-toe (owner, Dec 16 2026): a 3×3 grid of 2 ft squares painted on the green, the near
/// edge at the set distance. Players take turns; a putt that stops (ball center) inside an open
/// square marks it. Stopping outside the grid or in a marked square marks nothing.
public struct TicTacToe: Sendable {
    public enum Outcome: Sendable, Equatable {
        case marked(square: Int)
        case alreadyTaken(square: Int)
        case missed
    }

    public static let defaultSquareFt = 2.0
    /// Three in a row: rows, columns, diagonals (squares numbered row by row from the near left).
    public static let lines: [[Int]] = [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]]

    public let nearM: Double
    public let squareM: Double
    /// Who marked each square (0 = X, the first player; 1 = O), nil = open.
    public private(set) var board: [Int?] = Array(repeating: nil, count: 9)
    /// Whose putt is next (0 or 1).
    public private(set) var turn = 0
    public private(set) var winner: Int?
    public private(set) var winningLine: [Int]?
    public private(set) var putts = 0
    public var isDraw: Bool { winner == nil && board.allSatisfy { $0 != nil } }
    public var isOver: Bool { winner != nil || isDraw }

    public init(nearFt: Double = GameDistance.defaultFt, squareFt: Double = defaultSquareFt, firstPlayer: Int = 0) {
        nearM = Units.meters(fromFeet: nearFt)
        squareM = Units.meters(fromFeet: squareFt)
        turn = firstPlayer == 1 ? 1 : 0
    }

    /// Square `i`'s center: row i/3 (0 = nearest), column i%3 (0 = left).
    public func center(of i: Int) -> Vec2 {
        let row = Double(i / 3), col = Double(i % 3)
        return Vec2(nearM + (row + 0.5) * squareM, (1 - col) * squareM)
    }

    /// The square a resting ball is in (its center inside the square), nil outside the grid.
    public func square(at p: Vec2) -> Int? {
        let along = (p.x - nearM) / squareM
        let across = (1.5 * squareM - p.y) / squareM  // 0 at the left edge
        guard along >= 0, along < 3, across >= 0, across < 3 else { return nil }
        return Int(along) * 3 + Int(across)
    }

    /// The far corner of the grid, for framing the camera.
    public var farM: Double { nearM + 3 * squareM }

    @discardableResult
    public mutating func play(restingAt p: Vec2) -> Outcome {
        guard !isOver else { return .missed }
        putts += 1
        let outcome: Outcome
        if let s = square(at: p) {
            if board[s] == nil {
                board[s] = turn
                outcome = .marked(square: s)
                if let line = Self.lines.first(where: { l in l.allSatisfy { board[$0] == turn } }) {
                    winner = turn
                    winningLine = line
                }
            } else {
                outcome = .alreadyTaken(square: s)
            }
        } else {
            outcome = .missed
        }
        if !isOver { turn = 1 - turn }
        return outcome
    }
}

// MARK: - Cup pong

/// Cup pong (owner, Dec 16 2026): like beer pong with a putter. Each player putts at his own
/// rack of 10 cups (a triangle, point toward him, front cup at the set distance); only a holed
/// putt counts and takes that cup away. Two putts a turn; both holed = "balls back", two more.
/// First to clear his rack wins, but if the first player clears it the second gets a rebuttal:
/// he keeps putting until he misses, and clearing his too means overtime (3 cups each).
public struct CupPong: Sendable {
    public enum Phase: Sendable, Equatable {
        case playing
        /// The second player putting to tie after the first cleared his rack.
        case rebuttal
        case over(winner: Int)
    }

    public enum Outcome: Sendable, Equatable {
        case sank(cup: Int)
        case missed
    }

    /// Cup centers 1 ft apart: wide enough that a ball can roll between the front cups, close
    /// enough that a putt hit through the gap meets the next row. CupPongTests checks a decent
    /// amateur makes about half his putts at a full rack from 10 ft.
    public static let defaultSpacingFt = 1.0
    public static let shotsPerTurn = 2
    public static let rackRows = 4
    public static let overtimeRows = 2

    public let frontM: Double
    public let spacingM: Double
    /// Cups left in each player's rack (indices into `cupPositions(rows:)` of the current rack).
    public private(set) var cups: [[Bool]]
    public private(set) var rows: Int
    public private(set) var turn = 0
    public private(set) var shotsLeft = shotsPerTurn
    /// Holed in this turn so far (balls back when it equals the shots of the turn).
    public private(set) var madeThisTurn = 0
    public private(set) var phase: Phase = .playing
    public private(set) var overtime = false
    public private(set) var putts: [Int] = [0, 0]
    public private(set) var made: [Int] = [0, 0]
    public private(set) var ballsBack = false

    public init(frontFt: Double = GameDistance.defaultFt, spacingFt: Double = defaultSpacingFt) {
        frontM = Units.meters(fromFeet: frontFt)
        spacingM = Units.meters(fromFeet: spacingFt)
        rows = Self.rackRows
        let n = Self.cupCount(rows: Self.rackRows)
        cups = [Array(repeating: true, count: n), Array(repeating: true, count: n)]
    }

    public static func cupCount(rows: Int) -> Int { rows * (rows + 1) / 2 }

    /// Every cup spot in a rack of `rows` rows: row r (0 = the point, nearest) has r + 1 cups.
    public static func cupPositions(rows: Int, frontM: Double, spacingM: Double) -> [Vec2] {
        let rowGap = spacingM * 3.0.squareRoot() / 2
        var out: [Vec2] = []
        for r in 0..<rows {
            for j in 0...r {
                out.append(Vec2(frontM + Double(r) * rowGap, (Double(r) / 2 - Double(j)) * spacingM))
            }
        }
        return out
    }

    public var positions: [Vec2] { Self.cupPositions(rows: rows, frontM: frontM, spacingM: spacingM) }

    /// The cups the player to putt is aiming at, with their index in the rack.
    public var liveCups: [(index: Int, position: Vec2)] {
        let pos = positions
        return cups[turn].indices.filter { cups[turn][$0] }.map { ($0, pos[$0]) }
    }

    public func cupsLeft(_ player: Int) -> Int { cups[player].filter { $0 }.count }
    public var winner: Int? { if case .over(let w) = phase { return w }; return nil }
    public var isOver: Bool { winner != nil }
    /// The back row, for framing the camera.
    public var farM: Double { frontM + Double(rows - 1) * spacingM * 3.0.squareRoot() / 2 }

    /// A putt that dropped in `liveCups[i]` (the roll's cup index when it's simulated on
    /// `liveCups`' positions), nil = missed. Build 62 passed that index as a rack index, so once a
    /// cup was gone the wrong cup came off, or one already sunk ("Already gone").
    @discardableResult
    public mutating func play(holedLiveCup i: Int?) -> Outcome {
        let live = liveCups
        guard let i else { return play(holedCup: nil) }
        guard live.indices.contains(i) else { return play(holedCup: nil) }
        return play(holedCup: live[i].index)
    }

    /// A putt by the player whose turn it is: `cup` is the rack index it dropped in, nil = missed.
    @discardableResult
    public mutating func play(holedCup cup: Int?) -> Outcome {
        guard !isOver else { return .missed }
        let p = turn
        putts[p] += 1
        ballsBack = false
        var outcome = Outcome.missed
        if let c = cup, c >= 0, c < cups[p].count, cups[p][c] {
            cups[p][c] = false
            made[p] += 1
            madeThisTurn += 1
            outcome = .sank(cup: c)
        }
        let cleared = cupsLeft(p) == 0

        switch phase {
        case .over:
            break
        case .rebuttal:
            if outcome == .missed {
                phase = .over(winner: 0)
            } else if cleared {
                startOvertime()
            }
        case .playing:
            if cleared {
                if p == 0 {
                    phase = .rebuttal
                    turn = 1
                    shotsLeft = Int.max
                    madeThisTurn = 0
                } else {
                    phase = .over(winner: 1)
                }
                return outcome
            }
            shotsLeft -= 1
            if shotsLeft == 0 {
                if madeThisTurn == Self.shotsPerTurn {
                    ballsBack = true
                    shotsLeft = Self.shotsPerTurn
                } else {
                    turn = 1 - turn
                    shotsLeft = Self.shotsPerTurn
                }
                madeThisTurn = 0
            }
        }
        return outcome
    }

    private mutating func startOvertime() {
        overtime = true
        rows = Self.overtimeRows
        let n = Self.cupCount(rows: rows)
        cups = [Array(repeating: true, count: n), Array(repeating: true, count: n)]
        phase = .playing
        turn = 0
        shotsLeft = Self.shotsPerTurn
        madeThisTurn = 0
    }
}

// MARK: - Darts

/// A dartboard painted on the green (owner, Dec 16 2026: "like an actual dartboard… the scoring
/// works the same as darts"). The standard board's wedges and order, the cup as the bullseye.
/// The treble and double rings are widened to 4 in (on a real board they're narrower than a
/// golf ball, so a ball could hardly stop in one), the rest scaled to a 3 ft radius.
public struct Dartboard: Sendable, Equatable {
    /// Wedge numbers clockwise from the top (the far side, straight up the target line).
    public static let numbers = [20, 1, 18, 4, 13, 6, 10, 15, 2, 17, 3, 19, 7, 16, 8, 11, 14, 9, 12, 5]

    public enum Segment: Sendable, Equatable {
        case miss
        case single(Int)
        case double(Int)
        case treble(Int)
        case outerBull
        case bull

        public var points: Int {
            switch self {
            case .miss: return 0
            case .single(let n): return n
            case .double(let n): return 2 * n
            case .treble(let n): return 3 * n
            case .outerBull: return 25
            case .bull: return 50
            }
        }

        /// Counts as a double for a double-out finish (the bull is double 25).
        public var isDouble: Bool {
            switch self {
            case .double, .bull: return true
            default: return false
            }
        }

        /// "T20", "D16", "Bull", "25", "7", "Miss".
        public var label: String {
            switch self {
            case .miss: return "Miss"
            case .single(let n): return "\(n)"
            case .double(let n): return "D\(n)"
            case .treble(let n): return "T\(n)"
            case .outerBull: return "25"
            case .bull: return "Bull"
            }
        }
    }

    public var center: Vec2
    /// Owner, Dec 17 2026: a fixed layout, bull at 20 ft and the board 20 ft across, so it runs
    /// from 10 to 30 ft. Proportions of a real board except the treble and double bands: scaled
    /// they'd be 6 in wide, so they're 1 ft wide here to give a putt a fair chance of stopping in one.
    public static let centerFt = 20.0
    public var radiusM = Units.meters(fromFeet: 10)
    /// Ring edges as distances from the center. The bull is the cup (a ball resting over its edge counts).
    public var bullM = Units.meters(fromInches: 3)
    public var outerBullM = Units.meters(fromFeet: 1)
    public var trebleInnerM = Units.meters(fromFeet: 5.5)
    public var trebleOuterM = Units.meters(fromFeet: 6.5)
    public var doubleInnerM = Units.meters(fromFeet: 9)

    public init(centerFt: Double = Dartboard.centerFt) {
        center = Vec2(Units.meters(fromFeet: centerFt), 0)
    }

    /// Wedge (index into `numbers`) for a direction from the center: 0 straight away from the
    /// golfer, going clockwise as seen from above with the golfer at the bottom (to his right).
    public static func wedge(of d: Vec2) -> Int {
        // Clockwise from +x (away) toward −y (his right).
        var deg = atan2(-d.y, d.x) * 180 / Double.pi
        if deg < 0 { deg += 360 }
        return Int(((deg + 9) / 18).rounded(.down)) % 20
    }

    /// The wedge's center direction (unit vector), the inverse of `wedge(of:)`.
    public static func direction(ofWedge w: Int) -> Vec2 {
        let rad = Double(w) * 18 * Double.pi / 180
        return Vec2(cos(rad), -sin(rad))
    }

    /// Where a ball that stopped at `p` (or dropped, `holed`) scores.
    public func segment(at p: Vec2, holed: Bool = false) -> Segment {
        if holed { return .bull }
        let d = p - center
        let r = d.length
        if r <= bullM { return .bull }
        if r <= outerBullM { return .outerBull }
        if r > radiusM { return .miss }
        let n = Self.numbers[Self.wedge(of: d)]
        if r >= doubleInnerM { return .double(n) }
        if r >= trebleInnerM && r <= trebleOuterM { return .treble(n) }
        return .single(n)
    }

    /// A spot in the middle of a segment, for tests and aiming help.
    public func spot(_ wedgeNumber: Int, ring: Double) -> Vec2 {
        let w = Self.numbers.firstIndex(of: wedgeNumber) ?? 0
        return center + Self.direction(ofWedge: w) * ring
    }
}

/// Darts on the dartboard: 301 or 501 counted down to exactly zero, three putts a turn, one to
/// four players. A turn that would go below zero (or to 1, or to zero without a double when
/// double-out is on) is a bust: the score goes back to where the turn started.
public struct DartsGame: Sendable {
    public static let dartsPerTurn = 3
    public static let startChoices = [301, 501]
    public static let maxPlayers = 4

    public struct Throw: Sendable, Equatable {
        public var player: Int
        public var segment: Dartboard.Segment
        public var bust: Bool
    }

    public let board: Dartboard
    public let start: Int
    public let doubleOut: Bool
    public let playerCount: Int
    public private(set) var scores: [Int]
    public private(set) var turn = 0
    /// Putts left in this turn.
    public private(set) var dartsLeft = dartsPerTurn
    /// This turn's throws so far (cleared when the next player steps up).
    public private(set) var turnThrows: [Dartboard.Segment] = []
    public private(set) var turnStartScore: Int
    public private(set) var winner: Int?
    public private(set) var throwsLog: [Throw] = []
    /// Full turns each player has finished.
    public private(set) var rounds: [Int]
    public var isOver: Bool { winner != nil }

    public init(players: Int, start: Int = 301, doubleOut: Bool = false, boardFt: Double = Dartboard.centerFt) {
        playerCount = min(Self.maxPlayers, max(1, players))
        self.start = start
        self.doubleOut = doubleOut
        board = Dartboard(centerFt: boardFt)
        scores = Array(repeating: start, count: playerCount)
        rounds = Array(repeating: 0, count: playerCount)
        turnStartScore = start
    }

    /// Plays a putt that stopped at `p` (or dropped in the cup) for the player whose turn it is.
    @discardableResult
    public mutating func play(restingAt p: Vec2, holed: Bool) -> Throw? {
        guard !isOver else { return nil }
        let seg = board.segment(at: p, holed: holed)
        let player = turn
        let after = scores[player] - seg.points
        var bust = false
        if after < 0 || (doubleOut && after == 1) || (doubleOut && after == 0 && !seg.isDouble) {
            bust = true
        }
        turnThrows.append(seg)
        dartsLeft -= 1
        let t = Throw(player: player, segment: seg, bust: bust)
        throwsLog.append(t)
        if bust {
            scores[player] = turnStartScore
            endTurn()
        } else {
            scores[player] = after
            if after == 0 {
                winner = player
                rounds[player] += 1
            } else if dartsLeft == 0 {
                endTurn()
            }
        }
        return t
    }

    /// Points scored this turn so far (0 after a bust).
    public var turnPoints: Int { turnStartScore - scores[turn] }

    private mutating func endTurn() {
        rounds[turn] += 1
        turn = (turn + 1) % playerCount
        dartsLeft = Self.dartsPerTurn
        turnThrows = []
        turnStartScore = scores[turn]
    }

    /// Average points per putt for a player (bust putts count as scored, the usual "3-dart average"/3).
    public func average(_ player: Int) -> Double? {
        let mine = throwsLog.filter { $0.player == player }
        guard !mine.isEmpty else { return nil }
        return Double(start - scores[player]) / Double(mine.count)
    }
}

// MARK: - Results

/// One finished (or abandoned) game, saved in each player's folder: the stats screen's game
/// history and head-to-head come from these.
public struct GameRecord: Codable, Equatable, Sendable {
    public var id: UUID
    /// "circles", "tictactoe", "cuppong", "darts".
    public var game: String
    public var playedAt: Date
    public var playerIDs: [UUID]
    public var playerNames: [String]
    /// Index into the players, nil for a draw or a one-player game.
    public var winner: Int?
    /// Per player: Circles points, darts points left, cups left, squares marked.
    public var scores: [Int]
    public var distanceFt: Double
    public var finished: Bool
    /// Circles: strokes gained over the game.
    public var strokesGained: Double?
    /// One line for the history list: "Cup pong · beat Player 2 · 3 cups left".
    public var detail: String

    public init(id: UUID = UUID(), game: String, playedAt: Date = Date(), playerIDs: [UUID], playerNames: [String],
                winner: Int?, scores: [Int], distanceFt: Double, finished: Bool, strokesGained: Double? = nil, detail: String) {
        self.id = id
        self.game = game
        self.playedAt = playedAt
        self.playerIDs = playerIDs
        self.playerNames = playerNames
        self.winner = winner
        self.scores = scores
        self.distanceFt = distanceFt
        self.finished = finished
        self.strokesGained = strokesGained
        self.detail = detail
    }

    /// Wins, losses and draws of `me` against `other` over finished two-or-more-player games.
    public static func headToHead(_ records: [GameRecord], me: UUID, other: UUID) -> (wins: Int, losses: Int, draws: Int) {
        var w = 0, l = 0, d = 0
        for r in records where r.finished && r.playerIDs.contains(me) && r.playerIDs.contains(other) {
            guard let win = r.winner else { d += 1; continue }
            if r.playerIDs[win] == me { w += 1 } else if r.playerIDs[win] == other { l += 1 }
        }
        return (w, l, d)
    }

    /// Best Circles score in `records` (highest points).
    public static func bestCircles(_ records: [GameRecord], player: UUID) -> GameRecord? {
        records.filter { $0.game == "circles" && $0.finished && $0.playerIDs.first == player }
            .max { ($0.scores.first ?? 0) < ($1.scores.first ?? 0) }
    }
}

// MARK: - Around the World

/// Around the World (owner, Dec 17 2026): six balls in a circle around the hole on a sloped
/// green, each coming at it from a different side so each breaks differently. Make all six to
/// move out a ring (5, 10, 15, 20 ft); miss one, even the sixth, and that ring starts over.
/// The score is the putts it took.
public struct AroundTheWorld: Sendable {
    public enum Outcome: Sendable, Equatable {
        case next
        /// Missed: back to the ring's first ball.
        case restart
        /// All six holed: on to the next ring (its index).
        case ringCleared(next: Int)
        case finished
    }

    public static let ringsFt: [Double] = [5, 10, 15, 20]
    public static let ballsPerRing = 6

    public let green: Green
    public let cup: Vec2
    /// Ball 1's direction from the cup: straight down the fall line, so the first putt is
    /// uphill; the others go round counterclockwise, 60° apart.
    public let firstAngleRad: Double
    public let startRing: Int
    /// A miss sends you back to 5 ft instead of the start of the ring.
    public let missRestartsGame: Bool
    public private(set) var ring: Int
    public private(set) var ball = 0
    public private(set) var putts = 0
    public private(set) var misses = 0
    public private(set) var isFinished = false
    /// Putts per ring until it was cleared.
    public private(set) var ringPutts: [Int]

    public init(green: Green, cup: Vec2? = nil, startRing: Int = 0, missRestartsGame: Bool = false) {
        self.green = green
        let c = cup ?? green.cups.first ?? .zero
        self.cup = c
        let g = green.gradient(at: c)
        // Downhill from the cup = −gradient; on dead flat ground just start straight below.
        firstAngleRad = g.length > 1e-6 ? atan2(-g.y, -g.x) : Double.pi
        self.startRing = min(Self.ringsFt.count - 1, max(0, startRing))
        self.missRestartsGame = missRestartsGame
        ring = self.startRing
        ringPutts = Array(repeating: 0, count: Self.ringsFt.count)
    }

    public var distanceM: Double { Units.meters(fromFeet: Self.ringsFt[ring]) }

    public func spot(ring r: Int, ball b: Int) -> Vec2 {
        let a = firstAngleRad + Double(b) * 2 * Double.pi / Double(Self.ballsPerRing)
        return cup + Vec2.unit(angleRad: a) * Units.meters(fromFeet: Self.ringsFt[r])
    }

    /// Where the next putt is played from.
    public var ballSpot: Vec2 { spot(ring: ring, ball: ball) }

    @discardableResult
    public mutating func record(holed: Bool) -> Outcome {
        guard !isFinished else { return .finished }
        putts += 1
        ringPutts[ring] += 1
        guard holed else {
            misses += 1
            ball = 0
            if missRestartsGame { ring = startRing }
            return .restart
        }
        ball += 1
        guard ball == Self.ballsPerRing else { return .next }
        ball = 0
        if ring + 1 >= Self.ringsFt.count {
            isFinished = true
            return .finished
        }
        ring += 1
        return .ringCleared(next: ring)
    }

    /// A round green with the cup in the middle, a tilt of 1.5–2.5 % and a couple of swells and
    /// swales, so the six putts of a ring break differently. The cup's own spot stays under 3 %
    /// and over 1 % (PHYSICS.md: cups on slopes a green could hold; and no dead-flat hole, or the
    /// short ring wouldn't break). Seeded: same seed, same green.
    public static func makeGreen(seed: UInt64, stimpFt: Double = 10) -> Green {
        var rng = SplitMix64(seed: seed)
        func uniform(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * Double(rng.next() >> 11) / Double(1 << 53) }
        let radiusM = 8.5
        let outline = (0..<120).map { i -> Vec2 in
            let t = 2 * Double.pi * Double(i) / 120
            return Vec2.unit(angleRad: t) * (radiusM * (1 + 0.04 * sin(3 * t + 0.7)))
        }
        for _ in 0..<50 {
            let tilt = uniform(0.015, 0.025)
            let dir = Vec2.unit(angleRad: uniform(0, 2 * Double.pi))
            var bumps: [(c: Vec2, amp: Double, w: Double)] = []
            for _ in 0..<3 {
                let c = Vec2.unit(angleRad: uniform(0, 2 * Double.pi)) * uniform(2.5, 6.5)
                bumps.append((c, uniform(-0.09, 0.09), uniform(1.8, 3.2)))
            }
            let h: (Vec2) -> Double = { p in
                var z = -tilt * p.dot(dir)
                for b in bumps { z += b.amp * exp(-(p - b.c).dot(p - b.c) / (2 * b.w * b.w)) }
                return z
            }
            let m = radiusM + GreenGenerator.marginM
            let heights = HeightGrid(min: Vec2(-m, -m), max: Vec2(m, m), cellSizeM: GreenGenerator.cellSizeM, height: h)
            let g = Green(name: "Around the World", seed: seed, stimpFt: stimpFt, outline: outline, heights: heights,
                          cups: [.zero])
            let cupSlope = g.gradient(at: .zero).length
            if cupSlope >= 0.01, cupSlope <= 0.03, GreenGenerator.maxSlope(g, around: .zero, radius: 7) <= 0.05 {
                return g
            }
        }
        // A plain tilt always passes.
        let heights = HeightGrid(min: Vec2(-13, -13), max: Vec2(13, 13), cellSizeM: GreenGenerator.cellSizeM) { -0.02 * $0.x }
        return Green(name: "Around the World", seed: seed, stimpFt: stimpFt, outline: outline, heights: heights, cups: [.zero])
    }
}

// MARK: - Land Grab

/// Land Grab (owner, Dec 17 2026; rules after Ataxx/Hexxagon's captures): a 2×5 grid of 2 ft
/// squares, near edge at the set distance. The two players take turns picking squares until each
/// owns five (or they're dealt at random). Then they take turns putting: a putt that stops in an
/// opponent's square that shares an edge with one of yours steals it, and any of his squares
/// that are then boxed in (every neighbor yours) flip too. A square just stolen can't be stolen
/// straight back on the next putt. Win by owning all ten, or the most after ten putts each
/// (level = a draw).
public struct LandGrab: Sendable {
    public enum Outcome: Sendable, Equatable {
        /// Stole `square`; `flipped` are the boxed-in squares that came with it.
        case stole(square: Int, flipped: [Int])
        /// Stopped in his square, but none of yours touches it.
        case notTouching(square: Int)
        /// Stopped in the square he just lost (locked for this putt).
        case locked(square: Int)
        /// Stopped in one of his own squares.
        case own(square: Int)
        case missed
    }

    public static let rows = 2
    public static let cols = 5
    public static let squaresEach = 5
    public static let defaultPuttsEach = 10

    public let nearM: Double
    public let squareM: Double
    public let puttsEach: Int
    /// Owner of each square (0 or 1), nil while still being picked. Numbered row by row from the
    /// near left: row 0 is the near row.
    public private(set) var owner: [Int?] = Array(repeating: nil, count: rows * cols)
    public private(set) var turn = 0
    public private(set) var putts = [0, 0]
    /// The square stolen by the last putt: the other player can't take it back on his next one.
    public private(set) var lockedSquare: Int?
    public private(set) var winner: Int?
    public private(set) var isOver = false

    public init(nearFt: Double = GameDistance.defaultFt, squareFt: Double = 2, puttsEach: Int = defaultPuttsEach) {
        nearM = Units.meters(fromFeet: nearFt)
        squareM = Units.meters(fromFeet: squareFt)
        self.puttsEach = max(1, puttsEach)
    }

    // MARK: Board

    public var squareCount: Int { Self.rows * Self.cols }

    public func center(of i: Int) -> Vec2 {
        let row = Double(i / Self.cols), col = Double(i % Self.cols)
        return Vec2(nearM + (row + 0.5) * squareM, (2 - col) * squareM)
    }

    public func square(at p: Vec2) -> Int? {
        let along = (p.x - nearM) / squareM
        let across = (2.5 * squareM - p.y) / squareM
        guard along >= 0, along < Double(Self.rows), across >= 0, across < Double(Self.cols) else { return nil }
        return Int(along) * Self.cols + Int(across)
    }

    public var farM: Double { nearM + Double(Self.rows) * squareM }

    /// Squares sharing an edge with `i`.
    public static func neighbors(of i: Int) -> [Int] {
        let r = i / cols, c = i % cols
        var out: [Int] = []
        if r > 0 { out.append(i - cols) }
        if r < rows - 1 { out.append(i + cols) }
        if c > 0 { out.append(i - 1) }
        if c < cols - 1 { out.append(i + 1) }
        return out
    }

    public func count(_ player: Int) -> Int { owner.filter { $0 == player }.count }

    // MARK: Picking

    public var picking: Bool { owner.contains { $0 == nil } }

    /// The player to pick (alternating, first player first) picks `square`. False if it's taken
    /// or picking is over.
    @discardableResult
    public mutating func pick(_ square: Int) -> Bool {
        guard picking, square >= 0, square < squareCount, owner[square] == nil else { return false }
        owner[square] = turn
        turn = 1 - turn
        if !picking { turn = 0 }
        return true
    }

    /// Deals the squares at random, five each.
    public mutating func deal(rng: inout SplitMix64) {
        var order = Array(0..<squareCount)
        for i in stride(from: order.count - 1, to: 0, by: -1) {
            let j = Int(rng.next() % UInt64(i + 1))
            order.swapAt(i, j)
        }
        owner = Array(repeating: nil, count: squareCount)
        for (k, s) in order.enumerated() { owner[s] = k % 2 }
        turn = 0
    }

    // MARK: Putting

    /// Opponent squares the player to putt may steal now.
    public var targets: [Int] {
        guard !picking, !isOver else { return [] }
        let me = turn
        return owner.indices.filter { s in
            owner[s] == 1 - me && s != lockedSquare && Self.neighbors(of: s).contains { owner[$0] == me }
        }
    }

    @discardableResult
    public mutating func play(restingAt p: Vec2) -> Outcome {
        guard !picking, !isOver else { return .missed }
        let me = turn
        putts[me] += 1
        var outcome = Outcome.missed
        var stolen: Int?
        if let s = square(at: p) {
            if owner[s] == me {
                outcome = .own(square: s)
            } else if s == lockedSquare {
                outcome = .locked(square: s)
            } else if !Self.neighbors(of: s).contains(where: { owner[$0] == me }) {
                outcome = .notTouching(square: s)
            } else {
                owner[s] = me
                stolen = s
                // Boxed in: every neighbor now his.
                var flipped: [Int] = []
                for q in owner.indices where owner[q] == 1 - me {
                    if Self.neighbors(of: q).allSatisfy({ owner[$0] == me }) { flipped.append(q) }
                }
                for q in flipped { owner[q] = me }
                outcome = .stole(square: s, flipped: flipped)
            }
        }
        lockedSquare = stolen
        if count(me) == squareCount {
            winner = me
            isOver = true
        } else if putts[0] >= puttsEach && putts[1] >= puttsEach {
            isOver = true
            let a = count(0), b = count(1)
            winner = a == b ? nil : (a > b ? 0 : 1)
        } else {
            turn = 1 - me
        }
        return outcome
    }
}
