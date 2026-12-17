import PuttCore
import SwiftUI

// MARK: - Models (plain values; the CI snapshot renders them too)

struct GameSetupModel {
    struct Row {
        var label: String
        var value: String
        var isStart = false
    }
    var kinds: [GameKind]
    var kind: GameKind
    var rows: [Row]
    var selected: Int
    var problem: String?
}

struct GameSetupActions {
    var back: () -> Void
    var pickKind: (GameKind) -> Void
    var select: (Int) -> Void
    var change: (Int) -> Void
    var start: () -> Void
}

struct GameHUDModel {
    struct ScoreRow {
        var name: String
        var color: Color
        var value: String
        var detail: String
        var active: Bool
    }
    var kind: GameKind
    var title: String
    var turnName: String
    var turnColor: Color
    var turnDetail: String
    var headline: String
    var headlineGood: Bool
    var status: String
    var statusColor: Color
    var notice: String?
    var over: Bool
    var rows: [ScoreRow]
    /// Mini board: owners row by row from the near left (tic-tac-toe 3×3, Land Grab 5×2).
    var board: [Int?]?
    var boardCols = 3
    var boardHighlight: [Int] = []
    /// Circles: per station, points so far and putts played.
    var stations: [(ft: Int, points: Int, putts: Int)] = []
    /// Around the World: rings (ft), the current one, balls holed on it.
    var atwRing = 0
    var atwBall = 0
    /// Darts: this turn's putts so far.
    var dartsTurn: [String] = []
    var gridOn: Bool
    var soundOn: Bool
    var footer: String
    /// Top of the aim pole on screen (0–1), for the card; nil hides it.
    var pinPoint: CGPoint? = nil
    var aimDistanceM = 0.0
    /// Around the World only (the other games are flat).
    var aimRiseM: Double? = nil
    /// Darts: what the aim point is on and what it scores ("Treble 20 · 60").
    var aimLabel: String? = nil
}

struct GameHUDActions {
    var menu: () -> Void
    var replay: () -> Void
    var grid: () -> Void
    var sound: () -> Void
    var rematch: () -> Void
    var quit: () -> Void = {}
    var aimLeft: () -> Void
    var aimRight: () -> Void
}

// MARK: - Setup screen

/// The Games screen on the TV: a row of game cards, then who's playing and the options.
struct GameSetupView: View {
    let m: GameSetupModel
    var actions: GameSetupActions?

    private static let lime = CourseSelectView.lime

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color.black.opacity(0.8), Color.black.opacity(0.55), Color.black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 26 * k) {
                    HStack(spacing: 18 * k) {
                        Label("Menu", systemImage: "chevron.left")
                            .font(TVFont.make(22 * k, .semibold))
                            .padding(.horizontal, 22 * k)
                            .padding(.vertical, 12 * k)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                            .tvTap(actions?.back)
                        Text("GAMES").font(TVFont.make(44 * k, .heavy)).tracking(3 * k)
                        Spacer()
                    }
                    HStack(spacing: 18 * k) {
                        ForEach(m.kinds) { kind in kindCard(kind, k) }
                    }
                    HStack(alignment: .top, spacing: 40 * k) {
                        VStack(alignment: .leading, spacing: 10 * k) {
                            Text(m.kind.rawValue.uppercased()).font(TVFont.make(64 * k, .heavy))
                            Text(m.kind.blurb).font(TVFont.make(28 * k, .medium)).opacity(0.85)
                            Text(m.kind.players).font(TVFont.make(22 * k, .bold)).foregroundColor(Self.lime)
                            if let p = m.problem {
                                Text(p).font(TVFont.make(24 * k, .bold)).foregroundColor(.orange).padding(.top, 10 * k)
                            }
                        }
                        .frame(width: 640 * k, alignment: .leading)
                        VStack(spacing: 8 * k) {
                            ForEach(m.rows.indices, id: \.self) { i in row(m.rows[i], i, k) }
                        }
                        .frame(maxWidth: 900 * k)
                    }
                    Spacer(minLength: 0)
                    Text("↑/↓ choose a line · ←/→ change it · N = new player · Return on Start to play · Esc = menu")
                        .font(TVFont.make(20 * k, .medium)).opacity(0.6)
                }
                .padding(.horizontal, 50 * k)
                .padding(.vertical, 34 * k)
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func kindCard(_ kind: GameKind, _ k: CGFloat) -> some View {
        let on = kind == m.kind
        return VStack(spacing: 10 * k) {
            Image(systemName: kind.symbol).font(.system(size: 54 * k, weight: .semibold))
            Text(kind.rawValue).font(TVFont.make(24 * k, .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            Text(kind.players).font(TVFont.make(16 * k, .semibold)).opacity(0.7)
        }
        .padding(.vertical, 22 * k)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16 * k).fill(Color.white.opacity(on ? 0.16 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16 * k).stroke(on ? Self.lime : Color.white.opacity(0.12), lineWidth: (on ? 4 : 1.5) * k))
        .tvTap(actions.map { a in { a.pickKind(kind) } })
    }

    private func row(_ r: GameSetupModel.Row, _ i: Int, _ k: CGFloat) -> some View {
        let on = i == m.selected
        return HStack(spacing: 16 * k) {
            if r.isStart {
                Spacer()
                Label("START", systemImage: "play.fill").font(TVFont.make(34 * k, .heavy))
                    .foregroundColor(on ? .black : .white)
                Spacer()
            } else {
                Text(r.label).font(TVFont.make(26 * k, .semibold)).opacity(0.75)
                    .frame(width: 260 * k, alignment: .leading)
                Image(systemName: "chevron.left").font(.system(size: 22 * k, weight: .bold)).opacity(on ? 0.9 : 0.3)
                    .tvTap(actions.map { a in { a.select(i); a.change(-1) } })
                Text(r.value).font(TVFont.make(32 * k, .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                Image(systemName: "chevron.right").font(.system(size: 22 * k, weight: .bold)).opacity(on ? 0.9 : 0.3)
                    .tvTap(actions.map { a in { a.select(i); a.change(1) } })
            }
        }
        .padding(.horizontal, 24 * k)
        .padding(.vertical, 14 * k)
        .background(RoundedRectangle(cornerRadius: 12 * k)
            .fill(r.isStart ? (on ? Self.lime : Self.lime.opacity(0.25)) : Color.white.opacity(on ? 0.14 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12 * k).stroke(on && !r.isStart ? Self.lime : Color.clear, lineWidth: 3 * k))
        .tvTap(rowTap(i, start: r.isStart))
    }

    private func rowTap(_ i: Int, start: Bool) -> (() -> Void)? {
        guard let a = actions else { return nil }
        if start { return { a.select(i); a.start() } }
        return { a.select(i) }
    }
}

// MARK: - In-game screen

/// The game's numbers over the green, readable from 8 ft: whose putt in the middle, the score
/// on the right, the last putt's result at the bottom.
struct GameHUDView: View {
    let m: GameHUDModel
    var actions: GameHUDActions?

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        TVToolbar(items: toolbarItems, k: k)
                        Spacer()
                        scoreboard(k)
                    }
                    Spacer()
                    Text(m.footer).font(TVFont.make(18 * k, .medium)).opacity(0.65)
                }
                .padding(.horizontal, 40 * k)
                .padding(.vertical, 34 * k)
                VStack(spacing: 14 * k) {
                    turnBanner(k)
                    if let n = m.notice {
                        banner(n, Color(red: 1, green: 0.45, blue: 0.4), k)
                    }
                    Spacer()
                    if !m.headline.isEmpty {
                        banner(m.headline, m.over ? CourseSelectView.lime : (m.headlineGood ? Color(red: 0.6, green: 1, blue: 0.6) : .orange), k)
                            .transition(.opacity)
                    }
                    if m.over {
                        Label("Return = play again · Esc = menu", systemImage: "arrow.counterclockwise")
                            .font(TVFont.make(26 * k, .bold))
                            .padding(.horizontal, 28 * k)
                            .padding(.vertical, 14 * k)
                            .background(Capsule().fill(Color.black.opacity(0.6)))
                            .tvTap(actions?.rematch)
                    } else {
                        HStack(spacing: 12 * k) {
                            Circle().fill(m.statusColor).frame(width: 18 * k, height: 18 * k)
                            Text(m.status).font(TVFont.make(26 * k, .heavy))
                        }
                        .padding(.horizontal, 26 * k)
                        .padding(.vertical, 12 * k)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                    }
                }
                .padding(.vertical, 34 * k)
                .frame(width: geo.size.width)
            }
            .overlay(pinMarker(geo.size, k))
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// The card on top of the aim pole, as in a round: distance, and on the dartboard the bed it's on.
    @ViewBuilder private func pinMarker(_ size: CGSize, _ k: CGFloat) -> some View {
        if let p = m.pinPoint, p.x > 0.05, p.x < 0.95, p.y > 0.08, p.y < 0.98 {
            VStack(spacing: 0) {
                VStack(spacing: 2 * k) {
                    Text(PlayController.distanceText(m.aimDistanceM)).font(TVFont.make(34 * k, .heavy))
                    if let label = m.aimLabel {
                        Rectangle().fill(Color.white.opacity(0.3)).frame(height: 1.5 * k)
                        Text(label).font(TVFont.make(22 * k, .heavy)).foregroundColor(CourseSelectView.lime)
                    }
                    if let rise = m.aimRiseM {
                        Rectangle().fill(Color.white.opacity(0.3)).frame(height: 1.5 * k)
                        let inches = Units.inches(fromMeters: rise)
                        HStack(spacing: 4 * k) {
                            Image(systemName: inches >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                                .foregroundColor(inches >= 0 ? CourseSelectView.lime : Color(red: 1, green: 0.6, blue: 0.3))
                            Text(String(format: "%.0f in", abs(inches)))
                        }
                        .font(TVFont.make(18 * k, .bold))
                    }
                }
                .padding(.horizontal, 16 * k)
                .padding(.vertical, 8 * k)
                .background(RoundedRectangle(cornerRadius: 10 * k).fill(Color.black.opacity(0.72)))
                .overlay(RoundedRectangle(cornerRadius: 10 * k).stroke(Color.white.opacity(0.5), lineWidth: 1.5 * k))
                Triangle().fill(Color.black.opacity(0.72)).frame(width: 22 * k, height: 14 * k)
            }
            .fixedSize()
            .position(x: p.x * size.width, y: p.y * size.height - 58 * k)
        }
    }

    private var toolbarItems: [TVToolbar.Item] {
        var items: [TVToolbar.Item] = [.init(symbol: "house.fill", label: "MENU", action: actions?.menu),
                                       .init(symbol: "play.circle", label: "REPLAY", action: actions?.replay)]
        if m.kind == .aroundTheWorld {
            items.append(.init(symbol: "square.grid.3x3", label: "GRID", on: m.gridOn, action: actions?.grid))
        }
        items.append(.init(symbol: m.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", label: "SOUND", on: m.soundOn,
                           action: actions?.sound))
        if !m.over { items.append(.init(symbol: "xmark.circle", label: "QUIT", action: actions?.quit)) }
        return items
    }

    private func turnBanner(_ k: CGFloat) -> some View {
        VStack(spacing: 4 * k) {
            Text(m.title).font(TVFont.make(18 * k, .heavy)).tracking(3 * k).opacity(0.75)
            HStack(spacing: 14 * k) {
                Circle().fill(m.turnColor).frame(width: 26 * k, height: 26 * k)
                Text(m.turnName).font(TVFont.make(46 * k, .heavy)).lineLimit(1)
            }
            Text(m.turnDetail).font(TVFont.make(24 * k, .semibold)).opacity(0.85)
            if !m.dartsTurn.isEmpty {
                HStack(spacing: 10 * k) {
                    ForEach(m.dartsTurn.indices, id: \.self) { i in
                        Text(m.dartsTurn[i]).font(TVFont.make(24 * k, .heavy))
                            .padding(.horizontal, 14 * k).padding(.vertical, 4 * k)
                            .background(Capsule().fill(Color.white.opacity(0.15)))
                    }
                }
            }
        }
        .modifier(SimPanel(k: k, accent: m.turnColor))
    }

    private func banner(_ text: String, _ color: Color, _ k: CGFloat) -> some View {
        Text(text)
            .font(TVFont.make(48 * k, .heavy))
            .foregroundColor(color)
            .multilineTextAlignment(.center)
            .modifier(SimPanel(k: k, accent: color))
    }

    private func scoreboard(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10 * k) {
            ForEach(m.rows.indices, id: \.self) { i in
                let r = m.rows[i]
                HStack(spacing: 14 * k) {
                    RoundedRectangle(cornerRadius: 3 * k).fill(r.color).frame(width: 8 * k, height: 46 * k)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(r.name).font(TVFont.make(24 * k, .bold)).lineLimit(1)
                        Text(r.detail).font(TVFont.make(15 * k, .semibold)).opacity(0.7).lineLimit(1)
                    }
                    Spacer(minLength: 10 * k)
                    Text(r.value).font(TVFont.make(44 * k, .heavy)).monospacedDigit()
                }
                .padding(.horizontal, 12 * k)
                .padding(.vertical, 6 * k)
                .background(RoundedRectangle(cornerRadius: 10 * k).fill(Color.white.opacity(r.active ? 0.16 : 0.0)))
            }
            if let b = m.board { miniBoard(b, k) }
            if !m.stations.isEmpty { stationsTable(k) }
            if m.kind == .aroundTheWorld { ringsView(k) }
        }
        .frame(width: 380 * k)
        .modifier(SimPanel(k: k, accent: nil))
    }

    private func miniBoard(_ b: [Int?], _ k: CGFloat) -> some View {
        let cols = m.boardCols
        let rows = b.count / max(cols, 1)
        let cell: CGFloat = (cols > 3 ? 56 : 74) * k
        return VStack(spacing: 4 * k) {
            // Far row on top, as on the green.
            ForEach((0..<rows).reversed(), id: \.self) { r in
                HStack(spacing: 4 * k) {
                    ForEach(0..<cols, id: \.self) { c in
                        let i = r * cols + c
                        ZStack {
                            RoundedRectangle(cornerRadius: 6 * k)
                                .fill(cellColor(b[i]))
                            if m.kind == .ticTacToe, let p = b[i] {
                                Text(p == 0 ? "X" : "O").font(TVFont.make(42 * k, .heavy)).foregroundColor(GameColors.color(p))
                            }
                        }
                        .frame(width: cell, height: cell)
                        .overlay(RoundedRectangle(cornerRadius: 6 * k)
                            .stroke(m.boardHighlight.contains(i) ? Color.white : Color.clear, lineWidth: 3 * k))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6 * k)
    }

    private func cellColor(_ owner: Int?) -> Color {
        guard let p = owner else { return Color.white.opacity(0.08) }
        return GameColors.color(p).opacity(m.kind == .ticTacToe ? 0.25 : 0.7)
    }

    private func ballColor(ring r: Int, ball b: Int) -> Color {
        if m.over || r < m.atwRing || (r == m.atwRing && b < m.atwBall) { return r <= m.atwRing ? CourseSelectView.lime : Color.white.opacity(0.18) }
        return r == m.atwRing && b == m.atwBall ? Color.white : Color.white.opacity(0.18)
    }

    private func stationsTable(_ k: CGFloat) -> some View {
        VStack(spacing: 4 * k) {
            ForEach(m.stations.indices, id: \.self) { i in
                let s = m.stations[i]
                HStack {
                    Text("\(s.ft) ft").font(TVFont.make(22 * k, .bold)).frame(width: 80 * k, alignment: .leading)
                    HStack(spacing: 6 * k) {
                        ForEach(0..<CirclesGame.puttsPerStation, id: \.self) { j in
                            Circle().fill(j < s.putts ? CourseSelectView.lime : Color.white.opacity(0.18)).frame(width: 14 * k, height: 14 * k)
                        }
                    }
                    Spacer()
                    Text(s.putts > 0 ? "\(s.points)" : "–").font(TVFont.make(24 * k, .heavy)).monospacedDigit()
                }
            }
        }
        .padding(.top, 6 * k)
    }

    private func ringsView(_ k: CGFloat) -> some View {
        VStack(spacing: 6 * k) {
            ForEach(AroundTheWorld.ringsFt.indices.reversed(), id: \.self) { r in
                HStack {
                    Text("\(Int(AroundTheWorld.ringsFt[r])) ft").font(TVFont.make(22 * k, .bold)).frame(width: 80 * k, alignment: .leading)
                    HStack(spacing: 6 * k) {
                        ForEach(0..<AroundTheWorld.ballsPerRing, id: \.self) { b in
                            Circle().fill(ballColor(ring: r, ball: b)).frame(width: 16 * k, height: 16 * k)
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(.top, 6 * k)
    }
}

// MARK: - Building the models

extension PlayController {
    var gameSetupScreen: GameSetupModel? {
        guard gameSetupOpen, !menuOpen else { return nil }
        let s = gameSetup
        let rows: [GameSetupModel.Row] = s.rows.map { row -> GameSetupModel.Row in
            switch row {
            case .game: return .init(label: "Game", value: s.kind.rawValue)
            case .player(let i):
                let name = playerFor(s.seats[i], seat: i)?.name ?? "—"
                let label: String
                if s.kind == .ticTacToe { label = i == 0 ? "Player X" : "Player O" } else { label = "Player \(i + 1)" }
                return .init(label: label, value: name)
            case .distance:
                let what = s.kind == .cupPong ? "Front cup" : "Nearest squares"
                return .init(label: what, value: "\(Int(s.distanceFt)) ft")
            case .squares: return .init(label: "Squares", value: String(format: "%g ft", s.squareFt))
            case .dartsStart: return .init(label: "Game", value: "\(s.dartsStart)")
            case .doubleOut: return .init(label: "Finish", value: s.doubleOut ? "On a double" : "Any exact finish")
            case .atwStart: return .init(label: "Start at", value: "\(Int(AroundTheWorld.ringsFt[s.atwStartRing])) ft")
            case .atwMiss: return .init(label: "A miss", value: s.atwBackToStart ? "Back to the start" : "Restarts the ring")
            case .atwGreen: return .init(label: "Green", value: "#\(s.atwSeed)")
            case .landDeal: return .init(label: "Squares", value: s.landDealRandom ? "Dealt at random" : "Picked in turns")
            case .start: return .init(label: "", value: "", isStart: true)
            }
        }
        return GameSetupModel(kinds: GameKind.allCases, kind: s.kind, rows: rows, selected: min(s.row, rows.count - 1),
                              problem: gameSetupProblem)
    }

    var gameSetupActions: GameSetupActions {
        GameSetupActions(back: { [weak self] in self?.closeGameSetup() },
                         pickKind: { [weak self] kind in
                             guard let self else { return }
                             self.gameSetup.row = 0
                             let all = GameKind.allCases
                             let from = all.firstIndex(of: self.gameSetup.kind) ?? 0
                             let to = all.firstIndex(of: kind) ?? 0
                             self.gameSetupChange(by: to - from)
                         },
                         select: { [weak self] i in self?.gameSetup.row = i },
                         change: { [weak self] d in self?.gameSetupChange(by: d) },
                         start: { [weak self] in self?.startGame() })
    }

    var gameHUD: GameHUDModel? {
        guard let g = game, !menuOpen, !gameSetupOpen, !profileOpen else { return nil }
        return GameHUDModel.make(g, rolling: rolling, status: statusText, statusColor: statusColor, notice: rejection ?? preparing,
                                 gridOn: gridVisible, soundOn: soundOn, pinPoint: rolling || resetPending ? nil : pinPoint)
    }

    var gameHUDActions: GameHUDActions {
        GameHUDActions(menu: { [weak self] in self?.openMenu() },
                       replay: { [weak self] in self?.replayLast() },
                       grid: { [weak self] in self?.gridVisible.toggle() },
                       sound: { [weak self] in self?.soundOn.toggle() },
                       rematch: { [weak self] in self?.rematch() },
                       quit: { [weak self] in self?.askQuit() },
                       aimLeft: { [weak self] in self?.gameArrow(left: true) },
                       aimRight: { [weak self] in self?.gameArrow(left: false) })
    }
}

extension GameHUDModel {
    /// The in-game screen for a game's state (the CI snapshots build it the same way).
    @MainActor static func make(_ g: GameState, rolling: Bool, status: String, statusColor: Color, notice: String?,
                                gridOn: Bool, soundOn: Bool, pinPoint: CGPoint? = nil) -> GameHUDModel {
        let turn = g.turn
        var rows: [GameHUDModel.ScoreRow] = []
        var title = g.kind.rawValue.uppercased()
        var detail = ""
        var board: [Int?]?
        var cols = 3
        var highlight: [Int] = []
        var stations: [(ft: Int, points: Int, putts: Int)] = []
        var dartsTurn: [String] = []
        let aimFt = Int(Units.feet(fromMeters: (g.aim - g.ballSpot).length).rounded())
        if let c = g.circles {
            let n = min(c.putts.count + 1, c.totalPutts)
            detail = c.isFinished ? "\(c.made) holed" : "Putt \(n) of \(c.totalPutts) · \(Int(Units.feet(fromMeters: c.currentTargetM).rounded())) ft"
            rows = [ScoreRow(name: g.players.first?.name ?? "", color: GameColors.color(0), value: "\(c.points)",
                          detail: String(format: "of %d · %+.2f SG", c.maxPoints, c.strokesGained), active: true)]
            stations = c.stationTotals.map { t -> (ft: Int, points: Int, putts: Int) in
                (ft: Int(Units.feet(fromMeters: t.distanceM).rounded()), points: t.points, putts: t.putts)
            }
        } else if let a = g.atw {
            detail = a.isFinished ? "Done in \(a.putts) putts" : "\(Int(AroundTheWorld.ringsFt[a.ring])) ft · ball \(a.ball + 1) of 6"
            rows = [ScoreRow(name: g.players.first?.name ?? "", color: GameColors.color(0), value: "\(a.putts)",
                          detail: "putts · \(a.misses) missed", active: true)]
        } else if let t = g.ttt {
            title += String(format: " · %g FT SQUARES", Units.feet(fromMeters: t.squareM))
            detail = (turn == 0 ? "X" : "O") + " to putt · aim \(aimFt) ft"
            rows = g.players.indices.map { i in
                ScoreRow(name: g.players[i].name, color: GameColors.color(i), value: i == 0 ? "X" : "O",
                      detail: "\(t.board.filter { $0 == i }.count) squares", active: i == turn && !t.isOver)
            }
            board = t.board
            highlight = t.winningLine ?? []
        } else if let p = g.pong {
            if p.overtime { title += " · OVERTIME" }
            switch p.phase {
            case .rebuttal: detail = "Rebuttal: hole every putt to stay alive"
            default: detail = "Putt \(CupPong.shotsPerTurn - p.shotsLeft + 1) of \(CupPong.shotsPerTurn)" + (p.ballsBack ? " · balls back" : "")
            }
            rows = g.players.indices.map { i in
                ScoreRow(name: g.players[i].name, color: GameColors.color(i), value: "\(p.cupsLeft(i))",
                      detail: "cups left · \(p.made[i]) of \(p.putts[i]) holed", active: i == turn && !p.isOver)
            }
        } else if let d = g.darts {
            title += " \(d.start)" + (d.doubleOut ? " · DOUBLE OUT" : "")
            detail = "Putt \(DartsGame.dartsPerTurn - d.dartsLeft + 1) of 3 · needs \(d.scores[turn])"
            rows = g.players.indices.map { i in
                ScoreRow(name: g.players[i].name, color: GameColors.color(i), value: "\(d.scores[i])",
                      detail: d.average(i).map { String(format: "%.1f a putt", $0) } ?? "–", active: i == turn && !d.isOver)
            }
            dartsTurn = d.turnThrows.map(\.label)
        } else if let l = g.land {
            if l.picking {
                detail = "Picking squares: \(l.count(0) + l.count(1)) of 10 taken"
            } else {
                detail = "Putt \(l.putts[turn] + 1) of \(l.puttsEach) · \(l.targets.count) squares to steal"
            }
            rows = g.players.indices.map { i in
                ScoreRow(name: g.players[i].name, color: GameColors.color(i), value: "\(l.count(i))",
                      detail: "squares · \(l.putts[i]) putts", active: i == turn && !l.isOver)
            }
            board = l.owner
            cols = LandGrab.cols
            highlight = l.picking ? [g.pickCursor] : l.targets
        }
        let over = g.isOver
        let name: String = over ? (g.winner.map { g.players[$0].name + " wins" } ?? (g.players.count > 1 ? "Draw" : "Finished")) : g.playerName
        var m = GameHUDModel(kind: g.kind, title: title, turnName: name, turnColor: GameColors.color(over ? (g.winner ?? 0) : turn),
                             turnDetail: detail, headline: rolling ? "" : g.headline, headlineGood: g.headlineGood,
                             status: status, statusColor: statusColor, notice: notice, over: over,
                             rows: rows, board: board, boardCols: cols, boardHighlight: highlight, stations: stations,
                             atwRing: g.atw?.ring ?? 0, atwBall: g.atw?.ball ?? 0, dartsTurn: dartsTurn,
                             gridOn: gridOn, soundOn: soundOn,
                             footer: "←/→ aim · ↑/↓ move the marker · click the green to aim · A = reset aim · Cmd+M = mulligan")
        if g.picking { m.footer = "←/→ and ↑/↓ move · Return or click = take the square" }
        m.pinPoint = pinPoint
        m.aimDistanceM = (g.aim - g.ballSpot).length
        if g.atw != nil { m.aimRiseM = g.green.rise(from: g.ballSpot, to: g.aim) }
        if let d = g.darts { m.aimLabel = Self.dartsLabel(d.board.segment(at: g.aim)) }
        return m
    }

    /// The bed the darts aim is on, and what it scores.
    static func dartsLabel(_ s: Dartboard.Segment) -> String {
        switch s {
        case .miss: return "Off the board · 0"
        case .single(let n): return "\(n) · \(n)"
        case .double(let n): return "Double \(n) · \(2 * n)"
        case .treble(let n): return "Treble \(n) · \(3 * n)"
        case .outerBull: return "Outer bull · 25"
        case .bull: return "Bull (hole it) · 50"
        }
    }
}
