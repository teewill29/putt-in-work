import PuttCore
import SwiftUI

/// Games on the TV: setup screen, keys, putts and saving. The game takes over the green while
/// it's on (`game != nil`); the menu, another mode or Esc from the setup screen leaves it.
extension PlayController {
    // MARK: Opening and closing

    /// The Games card: back into a game in progress, else the setup screen.
    func openGames() {
        menuOpen = false
        profileOpen = false
        scorecardOpen = false
        numbersOpen = false
        if let g = game, !g.isOver {
            gameSetupOpen = false
        } else {
            game = nil
            gameSetupOpen = true
            if gameSetup.seats[0] == nil || !seatIsValid(gameSetup.seats[0]) { gameSetup.seats[0] = roster.currentID }
            gameSetup.row = min(gameSetup.row, gameSetup.rows.count - 1)
        }
        showCurrent()
    }

    func closeGameSetup() {
        gameSetupOpen = false
        openMenu()
    }

    /// Leaves the game (saved as unfinished if anyone putted).
    func endGame() {
        if let g = game, !g.isOver { saveGameRecords(g) }
        game = nil
        gameSetupOpen = false
    }

    private func seatIsValid(_ id: UUID?) -> Bool {
        guard let id else { return true }
        return id == GameSetup.guestID || roster.players.contains { $0.id == id }
    }

    // MARK: Setup screen

    func gameSetupMove(by d: Int) {
        let n = gameSetup.rows.count
        gameSetup.row = ((gameSetup.row + d) % n + n) % n
    }

    /// ←/→ on a setup row.
    func gameSetupChange(by d: Int) {
        var s = gameSetup
        switch s.currentRow {
        case .game:
            let all = GameKind.allCases
            let i = all.firstIndex(of: s.kind) ?? 0
            s.kind = all[((i + d) % all.count + all.count) % all.count]
            for k in s.kind.maxPlayers..<4 { s.seats[k] = nil }
            s.row = 0
        case .player(let seat):
            s.seats[seat] = nextSeat(seat, from: s.seats, by: d)
        case .distance:
            s.distanceFt = GameDistance.step(s.distanceFt, by: d)
        case .squares:
            let choices = [1.0, 1.5, 2.0, 2.5, 3.0]
            let i = choices.firstIndex(of: s.squareFt) ?? 2
            s.squareFt = choices[min(choices.count - 1, max(0, i + d))]
        case .dartsStart:
            s.dartsStart = s.dartsStart == 301 ? 501 : 301
        case .doubleOut:
            s.doubleOut.toggle()
        case .atwStart:
            s.atwStartRing = ((s.atwStartRing + d) % AroundTheWorld.ringsFt.count + AroundTheWorld.ringsFt.count) % AroundTheWorld.ringsFt.count
        case .atwMiss:
            s.atwBackToStart.toggle()
        case .atwGreen:
            s.atwSeed = d > 0 ? s.atwSeed &+ 1 : max(1, s.atwSeed &- 1)
        case .landDeal:
            s.landDealRandom.toggle()
        case .start:
            break
        }
        gameSetup = s
    }

    /// The seat's next choice: roster players not in another seat, the guest, and (seats after
    /// the ones the game needs) empty.
    private func nextSeat(_ seat: Int, from seats: [UUID?], by d: Int) -> UUID? {
        let taken = Set(seats.enumerated().filter { $0.offset != seat }.compactMap { $0.element })
        var options: [UUID?] = roster.players.map(\.id).filter { !taken.contains($0) }
        options.append(GameSetup.guestID)  // guests can fill several seats
        if seat >= gameSetup.kind.minPlayers { options.append(nil) }
        let i = options.firstIndex { $0 == seats[seat] } ?? -1
        return options[((i + d) % options.count + options.count) % options.count]
    }

    func playerFor(_ id: UUID?, seat: Int) -> Player? {
        guard let id else { return nil }
        if id == GameSetup.guestID {
            return Player(id: GameSetup.guestID, name: seat == 0 ? "Guest" : "Guest \(seat + 1)", createdAt: Date(timeIntervalSince1970: 0))
        }
        return roster.players.first { $0.id == id }
    }

    /// Return on the setup screen: start from the Start row, else the same as →.
    func gameSetupChoose() {
        if gameSetup.currentRow == .start { startGame() } else { gameSetupChange(by: 1) }
    }

    var gameSetupProblem: String? {
        let n = gameSetup.seats.prefix(gameSetup.kind.maxPlayers).compactMap { $0 }.count
        if n < gameSetup.kind.minPlayers {
            return "\(gameSetup.kind.rawValue) needs \(gameSetup.kind.minPlayers) players: pick someone (or Guest) for each seat."
        }
        return nil
    }

    func startGame() {
        guard gameSetupProblem == nil else { rejection = gameSetupProblem; return }
        let s = gameSetup
        let players: [Player] = (0..<s.kind.maxPlayers).compactMap { playerFor(s.seats[$0], seat: $0) }
        var g = GameState(kind: s.kind, players: players, distanceFt: s.kind == .darts ? Dartboard.centerFt : s.distanceFt,
                          stimpFt: stimpFt, aim: .zero)
        switch s.kind {
        case .circles:
            g.circles = CirclesGame()
        case .aroundTheWorld:
            g.atw = AroundTheWorld(green: AroundTheWorld.makeGreen(seed: s.atwSeed, stimpFt: stimpFt),
                                   startRing: s.atwStartRing, missRestartsGame: s.atwBackToStart)
        case .ticTacToe:
            g.ttt = TicTacToe(nearFt: s.distanceFt, squareFt: s.squareFt)
        case .cupPong:
            g.pong = CupPong(frontFt: s.distanceFt)
        case .darts:
            g.darts = DartsGame(players: players.count, start: s.dartsStart, doubleOut: s.doubleOut)
        case .landGrab:
            var land = LandGrab(nearFt: s.distanceFt, squareFt: s.squareFt)
            if s.landDealRandom {
                var rng = SplitMix64(seed: UInt64(Date().timeIntervalSince1970 * 1000))
                land.deal(rng: &rng)
            }
            g.land = land
        }
        g.aim = g.defaultAim
        g.headline = g.picking ? "\(players[0].name): pick a square (arrows, Return)" : ""
        game = g
        gameSetupOpen = false
        menuOpen = false
        rejection = nil
        resetPending = false
        showCurrent()
    }

    /// Return when the game is over: the same game again, same players and options.
    func rematch() {
        guard let g = game, g.isOver else { return }
        startGame()
    }

    // MARK: Keys and clicks during a game

    /// Return / Page Down.
    func gameSkip() {
        guard var g = game else { return }
        if g.isOver { rematch(); return }
        if g.picking, var land = g.land {
            if land.pick(g.pickCursor) {
                g.land = land
                if land.picking {
                    g.headline = "\(g.players[land.turn].name): pick a square"
                    if let open = land.owner.firstIndex(where: { $0 == nil }) { g.pickCursor = open }
                } else {
                    g.headline = "Squares picked. \(g.players[0].name) putts first"
                    g.aim = g.defaultAim
                }
                game = g
                showCurrent()
            } else {
                rejection = "That square's taken: pick another."
            }
            return
        }
        if resetPending { showCurrent() }
    }

    /// ←/→: aim across the line (or move the pick cursor).
    func gameArrow(left: Bool) {
        guard var g = game, !rolling else { return }
        if g.picking {
            let c = g.pickCursor % LandGrab.cols
            let nc = min(LandGrab.cols - 1, max(0, c + (left ? -1 : 1)))
            g.pickCursor = g.pickCursor - c + nc
            game = g
            refreshGameMarkings()
            return
        }
        let dir = (g.aim - g.ballSpot).normalized
        g.aim = g.aim + Vec2(-dir.y, dir.x) * ((left ? 1 : -1) * g.aimStepM)
        game = g
        renderer?.setAim(g.aim)
        updateAimMarker()
    }

    /// ↑/↓: the aim marker farther or nearer along the line (or the pick cursor's row). Only the
    /// marker moves: how far the ball goes is the stroke.
    func gameUpDown(up: Bool) {
        guard var g = game, !rolling else { return }
        if g.picking {
            let r = g.pickCursor / LandGrab.cols
            let nr = min(LandGrab.rows - 1, max(0, r + (up ? 1 : -1)))
            g.pickCursor = nr * LandGrab.cols + g.pickCursor % LandGrab.cols
            game = g
            refreshGameMarkings()
            return
        }
        let step: Double
        if let t = g.ttt { step = t.squareM } else if let l = g.land { step = l.squareM }
        else if let p = g.pong { step = p.spacingM * 3.0.squareRoot() / 2 }
        else { step = Units.meters(fromInches: 6) }
        let v = g.aim - g.ballSpot
        let d = max(Units.meters(fromFeet: 2), v.length + (up ? step : -step))
        g.aim = g.ballSpot + v.normalized * d
        game = g
        renderer?.setAim(g.aim)
        updateAimMarker()
    }

    func gameResetAim() {
        guard var g = game, !rolling, !g.picking else { return }
        g.aim = g.defaultAim
        game = g
        renderer?.setAim(g.aim)
        updateAimMarker()
    }

    /// A click on the green during a game: aim there (or pick that square).
    func gameClicked(at p: Vec2) {
        guard var g = game, !rolling, !g.isOver else { return }
        if g.picking, let land = g.land {
            if let s = land.square(at: p) {
                g.pickCursor = s
                game = g
                gameSkip()
            }
            return
        }
        g.aim = p
        game = g
        renderer?.setAim(p)
        updateAimMarker()
    }

    // MARK: Putts

    func gameShot(_ m: ShotMeasurement, _ rend: GreenRenderer) {
        guard var g = game else { return }
        if g.isOver { rejection = "Game over. Return = play again, Esc = menu."; return }
        if g.picking { rejection = "Pick the squares first (arrows and Return, or click them)."; return }
        let ball = g.ballSpot
        let cups = g.cups
        let dir = atan2(g.aim.y - ball.y, g.aim.x - ball.x) + m.directionRad
        let roll = RollSimulator().simulate(on: g.green, from: ball, launchSpeedMps: m.rollOutSpeedMps, directionRad: dir,
                                            cups: cups)
        let holed = roll.outcome == .holed
        let rest: Vec2 = holed ? (roll.cupIndex.map { cups[$0] } ?? roll.finalPosition) : roll.finalPosition
        let shooter = g.turn
        let shooterName = g.playerName
        g.lastLogged = nil
        logGamePutt(&g, m: m, ball: ball, rest: rest, holed: holed, player: shooter)
        score(&g, rest: rest, holed: holed, cupIndex: roll.cupIndex, shooterName: shooterName)
        let after = g
        rolling = true
        resetPending = true
        SoundBoard.shared.strike(speedMps: m.speedMps)
        SoundBoard.shared.roll(roll)
        rend.play(roll) { [weak self] in
            guard let self else { return }
            self.rolling = false
            self.game = after
            self.refreshGameMarkings()
            self.saveGameRecords(after)
            if after.isOver { self.resetPending = false }
        }
    }

    /// Plays the putt into the game's rules and sets the headline.
    private func score(_ g: inout GameState, rest: Vec2, holed: Bool, cupIndex: Int?, shooterName: String) {
        g.headlineGood = true
        let shooter = g.turn
        if var c = g.circles {
            let cup = Vec2(c.currentTargetM, 0)
            if let p = c.record(holed: holed, leaveM: (rest - cup).length) {
                let sg = String(format: "%+.2f SG", p.strokesGained)
                if p.holed {
                    g.headline = "Holed! +\(p.points) · " + sg
                } else if let ring = p.ring {
                    g.headline = "Inside \(Int(CirclesGame.ringRadiiFt[ring])) ft: +\(p.points) · " + sg
                } else {
                    g.headline = "Outside the circles (" + Self.lengthText(p.leaveM) + ") · " + sg
                    g.headlineGood = false
                }
            }
            if c.isFinished {
                g.headline = "Finished: \(c.points) points · " + String(format: "%+.1f strokes gained", c.strokesGained)
            }
            g.circles = c
            g.aim = g.cupSpot
        } else if var a = g.atw {
            let ringFt = Int(AroundTheWorld.ringsFt[a.ring])
            let ballNo = a.ball + 1
            switch a.record(holed: holed) {
            case .next:
                g.headline = "Holed! \(ballNo) of \(AroundTheWorld.ballsPerRing) at \(ringFt) ft"
            case .restart:
                g.headline = a.missRestartsGame ? "Missed: back to the start" : "Missed: \(ringFt) ft starts over"
                g.headlineGood = false
            case .ringCleared(let next):
                g.headline = "\(ringFt) ft cleared! On to \(Int(AroundTheWorld.ringsFt[next])) ft"
            case .finished:
                g.headline = "Around the world in \(a.putts) putts!"
            }
            g.atw = a
            g.aim = a.cup
        } else if var t = g.ttt {
            switch t.play(restingAt: rest) {
            case .marked(let s):
                g.headline = "\(shooterName) takes the " + Self.tttNames[s]
            case .alreadyTaken(let s):
                g.headline = "The \(Self.tttNames[s]) is taken: no mark"
                g.headlineGood = false
            case .missed:
                g.headline = "Missed the grid: no mark"
                g.headlineGood = false
            }
            if let w = t.winner { g.headline = "\(g.players[w].name) wins! Three in a row" }
            else if t.isDraw { g.headline = "Cat's game: a draw" }
            g.ttt = t
        } else if var p = g.pong {
            let wasOvertime = p.overtime
            // The roll numbers only the cups still standing (`liveCups`), not the rack.
            let outcome = p.play(holedLiveCup: cupIndex)
            switch outcome {
            case .sank:
                let left = p.cupsLeft(shooter)
                g.headline = "Sank it! " + (left == 0 ? "Rack cleared" : "\(left) cups left")
            case .missed:
                g.headline = holed ? "Already gone: no cup" : "Missed"
                g.headlineGood = false
            }
            if p.ballsBack { g.headline = "Balls back! Two more" }
            if p.phase == .rebuttal { g.headline = "Rebuttal: \(g.players[1].name) keeps putting until a miss" }
            if p.overtime && !wasOvertime { g.headline = "Overtime! Three cups each" }
            if let w = p.winner { g.headline = "\(g.players[w].name) wins!" }
            g.pong = p
            g.aim = g.defaultAim
        } else if var d = g.darts {
            if let t = d.play(restingAt: rest, holed: holed) {
                let seg = t.segment
                if t.bust {
                    g.headline = "Bust! Back to \(d.scores[t.player])"
                    g.headlineGood = false
                } else if seg == .miss {
                    g.headline = "Off the board: 0"
                    g.headlineGood = false
                } else {
                    g.headline = "\(seg.label) · \(seg.points)"
                }
            }
            if let w = d.winner { g.headline = "Checkout! \(g.players[w].name) wins" }
            g.darts = d
        } else if var l = g.land {
            switch l.play(restingAt: rest) {
            case .stole(_, let flipped):
                g.headline = "\(shooterName) steals a square" + (flipped.isEmpty ? "" : " and boxes in \(flipped.count) more")
            case .notTouching:
                g.headline = "Not touching your squares: no steal"
                g.headlineGood = false
            case .locked:
                g.headline = "Just stolen: it can't go straight back"
                g.headlineGood = false
            case .own:
                g.headline = "Your own square"
                g.headlineGood = false
            case .missed:
                g.headline = "Missed the squares"
                g.headlineGood = false
            }
            if l.isOver {
                g.headline = l.winner.map { "\(g.players[$0].name) wins, \(l.count($0)) squares to \(l.count(1 - $0))" } ?? "A draw, 5 squares each"
            }
            g.land = l
            g.aim = g.defaultAim
        }
    }

    static let tttNames = ["near left", "near middle", "near right", "middle left", "center", "middle right",
                           "far left", "far middle", "far right"]

    /// Circles and Around the World putts go in the player's session file (they're putts at a
    /// hole); the party games' don't (there's no hole to measure a leave from).
    private func logGamePutt(_ g: inout GameState, m: ShotMeasurement, ball: Vec2, rest: Vec2, holed: Bool, player: Int) {
        guard g.kind == .circles || g.kind == .aroundTheWorld, g.players.indices.contains(player) else { return }
        let p = g.players[player]
        guard p.id != GameSetup.guestID else { return }
        let cup = g.cupSpot
        let u = (cup - ball).normalized, n = Vec2(-u.y, u.x)
        let aimOffset = (g.aim - cup).dot(n)
        let rec = PuttRecord(time: Date(), mode: g.kind.key, stimpFt: g.stimpFt, distanceToHoleM: (cup - ball).length,
                             riseM: g.green.rise(from: ball, to: cup), launchSpeedMps: m.speedMps,
                             rollOutSpeedMps: m.rollOutSpeedMps, startLineRad: m.directionRad, aimOffsetM: aimOffset,
                             holed: holed, rolledM: (rest - ball).length, longM: holed ? 0 : (rest - cup).dot(u),
                             leftM: holed ? 0 : (rest - cup).dot(n), leaveM: holed ? 0 : (rest - cup).length)
        let st: SessionStore
        if let s = g.stores[p.id] { st = s } else {
            st = SessionStore(folder: PlayerStore.sessions(p.id))
            g.stores[p.id] = st
        }
        st.add(rec)
        g.lastLogged = p.id
        saveNote = st.lastError
        profileData[p.id] = nil
    }

    // MARK: Saving results

    func saveGameRecords(_ g: GameState) {
        let played: Bool = {
            if let c = g.circles { return !c.putts.isEmpty }
            if let a = g.atw { return a.putts > 0 }
            if let t = g.ttt { return t.putts > 0 }
            if let p = g.pong { return p.putts.reduce(0, +) > 0 }
            if let d = g.darts { return !d.throwsLog.isEmpty }
            if let l = g.land { return l.putts.reduce(0, +) > 0 }
            return false
        }()
        guard played else { return }
        var scores: [Int] = []
        var detail = g.kind.rawValue
        var sg: Double?
        if let c = g.circles {
            scores = [c.points]
            sg = c.strokesGained
            detail += " · \(c.points) of \(c.maxPoints) points · \(c.made) holed"
        } else if let a = g.atw {
            scores = [a.putts]
            detail += a.isFinished ? " · round the world in \(a.putts) putts" : " · reached \(Int(AroundTheWorld.ringsFt[a.ring])) ft in \(a.putts) putts"
        } else if let t = g.ttt {
            scores = (0..<2).map { p in t.board.filter { $0 == p }.count }
        } else if let p = g.pong {
            scores = (0..<2).map { p.cupsLeft($0) }
            detail += " · cups left \(scores[0])–\(scores[1])"
        } else if let d = g.darts {
            scores = d.scores
            detail += " \(d.start) · left " + d.scores.map(String.init).joined(separator: ", ")
        } else if let l = g.land {
            scores = (0..<2).map { l.count($0) }
            detail += " · squares \(scores[0])–\(scores[1])"
        }
        if let w = g.winner { detail += " · \(g.players[w].name) won" } else if g.isOver && g.players.count > 1 { detail += " · draw" }
        let rec = GameRecord(id: g.id, game: g.kind.key, playedAt: g.startedAt, playerIDs: g.players.map(\.id),
                             playerNames: g.players.map(\.name), winner: g.winner, scores: scores, distanceFt: g.distanceFt,
                             finished: g.isOver, strokesGained: sg, detail: detail)
        for p in g.players where p.id != GameSetup.guestID {
            if let e = PlayerStore.saveGame(rec, for: p.id) { saveNote = e }
            profileData[p.id] = nil
        }
    }

    /// Mulligan: the game as it was before the last putt; the putt stays in the session files,
    /// flagged.
    func restoreGame(_ before: GameState) {
        // The putt taken back is its player's last record (when it was logged at all).
        if let now = game, let id = now.lastLogged, let st = now.stores[id] {
            st.markMulligan(puttsFrom: max(0, st.records.count - 1), readsFrom: st.reads.count)
        }
        var g = before
        g.headline = "Mulligan: putt it again"
        g.headlineGood = true
        game = g
        saveGameRecords(g)
    }

    // MARK: Scene

    func showGame(_ rend: GreenRenderer) {
        guard let g = game else {
            // Setup screen: the practice green from the air.
            resetGameDecor(rend)
            rend.load(green: Self.practiceGreen, id: GameState.practiceGreenID)
            rend.showOverview(ball: .zero, cup: Vec2(Units.meters(fromFeet: 15), 0))
            return
        }
        Self.dress(rend, for: g)
        updateAimMarker()
        if g.kind == .aroundTheWorld {
            let map = SlopeMap.make(green: g.green, ball: g.ballSpot, cup: g.cupSpot)
            slopeMap = map
            slopeImage = SlopeMapImage.make(map)
        }
    }

    /// The game's green, markings and camera (also used by the CI snapshots).
    static func dress(_ rend: GreenRenderer, for g: GameState) {
        rend.zoneRadiusM = nil
        rend.load(green: g.green, id: g.greenID)
        rend.showsCup = g.kind == .circles || g.kind == .aroundTheWorld || g.kind == .darts
        rend.showsFlag = g.kind == .circles || g.kind == .aroundTheWorld
        rend.framePoints = g.framePoints
        rend.setMarkings(markings(g))
        rend.place(ball: g.ballSpot, cup: g.cupSpot, aim: g.picking ? g.cupSpot : g.aim)
    }

    /// Back to a plain green for the other modes.
    func resetGameDecor(_ rend: GreenRenderer) {
        rend.setMarkings([])
        if !rend.showsCup { rend.showsCup = true }
        if !rend.showsFlag { rend.showsFlag = true }
        rend.framePoints = []
    }

    func refreshGameMarkings() {
        guard let g = game, let rend = renderer else { return }
        rend.setMarkings(Self.markings(g))
    }

    static func markings(_ g: GameState) -> [GreenMarking] {
        var out: [GreenMarking] = []
        if let c = g.circles {
            let cup = Vec2(c.currentTargetM, 0)
            for (i, r) in CirclesGame.ringRadiiFt.enumerated() {
                let color = [NSColor(calibratedRed: 1, green: 0.85, blue: 0.25, alpha: 0.95),
                             NSColor(white: 1, alpha: 0.85), NSColor(white: 1, alpha: 0.55)][i]
                out.append(.ring(center: cup, radiusM: Units.meters(fromFeet: r), color: color, widthM: 0.03))
            }
        } else if let a = g.atw {
            for b in 0..<AroundTheWorld.ballsPerRing where b != a.ball {
                let done = b < a.ball
                out.append(.dot(center: a.spot(ring: a.ring, ball: b), radiusM: 0.05,
                                 color: done ? NSColor(calibratedRed: 0.4, green: 1, blue: 0.4, alpha: 0.9) : NSColor(white: 1, alpha: 0.9)))
            }
        } else if let t = g.ttt {
            if let img = GameArt.grid(cols: 3, rows: 3, squareM: t.squareM, owner: t.board, marks: true,
                                      highlight: t.winningLine ?? [], highlightColor: NSColor(calibratedRed: 1, green: 0.85, blue: 0.2, alpha: 1)) {
                out.append(.decal(image: img, center: Vec2(t.nearM + 1.5 * t.squareM, 0),
                                  sizeM: GameArt.gridSizeM(cols: 3, rows: 3, squareM: t.squareM)))
            }
        } else if let p = g.pong {
            for c in p.liveCups { out.append(.cup(center: c.position, rim: GameColors.nsColor(p.turn))) }
        } else if let d = g.darts {
            if let art = GameArt.dartboard(d.board) {
                out.append(.decal(image: art.image, center: d.board.center, sizeM: CGSize(width: art.sizeM, height: art.sizeM)))
            }
        } else if let l = g.land {
            let hi: [Int] = l.picking ? [g.pickCursor] : l.targets
            let color: NSColor = l.picking ? .white : GameColors.nsColor(l.turn)
            if let img = GameArt.grid(cols: LandGrab.cols, rows: LandGrab.rows, squareM: l.squareM, owner: l.owner, marks: false,
                                      highlight: hi, highlightColor: color, dim: l.lockedSquare.map { [$0] } ?? []) {
                out.append(.decal(image: img, center: Vec2(l.nearM + l.squareM, 0),
                                  sizeM: GameArt.gridSizeM(cols: LandGrab.cols, rows: LandGrab.rows, squareM: l.squareM)))
            }
        }
        return out
    }
}
