import PuttCore
import SwiftUI

/// The TV screens' models and click actions, built from the play state.
extension PlayController {
    var mainMenu: MainMenuModel? {
        guard menuOpen else { return nil }
        var inProgress: String?
        if let r = round, !r.isFinished, !r.scorecard.isEmpty {
            inProgress = r.course.name + " · thru \(r.scorecard.count)"
        }
        return MainMenuModel(selected: menuIndex, matCheckedAt: matCheckedAt, launchedAt: Self.launchedAt,
                             roundInProgress: inProgress, courseNames: Self.courses.map(\.name),
                             playerName: roster.current.name, playerCount: roster.players.count,
                             gameInProgress: game.flatMap { g in
                                 g.isOver ? nil : g.kind.rawValue + " · " + g.players.map(\.name).joined(separator: " and ")
                             })
    }

    var mainMenuActions: MainMenuActions {
        MainMenuActions(pick: { [weak self] i in self?.pickMenu(i) }, exit: { [weak self] in self?.closeTV() })
    }

    var roundHUD: RoundHUDModel? {
        guard modeChoice.isRound, !selecting, !menuOpen, !profileOpen, let r = round else { return nil }
        var m = RoundHUDModel.make(round: r, map: slopeMap, image: slopeImage, pinPoint: pinPoint, rolling: rolling,
                                   lastHeadline: lastGreenHeadline,
                                   showHeadline: lastGreenPutt != nil && !lastGreenHeadline.isEmpty && !rolling
                                       && (!r.holeDone || group?.holeDone == false),
                                   status: statusText, statusColor: statusColor, notice: rejection ?? preparing,
                                   gridOn: gridVisible, soundOn: soundOn)
        m.playerName = roundPlayerName
        m.standings = standingsText
        if let t = turnNote, !m.showHeadline, m.notice == nil, !rolling {
            m.lastHeadline = t
            m.lastColor = CourseSelectView.lime
            m.showHeadline = true
        }
        return m
    }

    var roundHUDActions: RoundHUDActions {
        RoundHUDActions(
            menu: { [weak self] in self?.openMenu() },
            scorecard: { [weak self] in
                guard let self else { return }
                self.scorecardOpen.toggle()
                self.statsTab = false
            },
            numbers: { [weak self] in self?.numbersOpen.toggle() },
            replay: { [weak self] in self?.replayLast() },
            grid: { [weak self] in self?.gridVisible.toggle() },
            sound: { [weak self] in self?.soundOn.toggle() },
            pickUp: { [weak self] in self?.pickUp() },
            quit: { [weak self] in self?.askQuit() },
            aimLeft: { [weak self] in self?.arrow(left: true) },
            aimRight: { [weak self] in self?.arrow(left: false) },
            aimReset: { [weak self] in self?.resetAim() })
    }

    var scorecardScreen: ScorecardScreen? {
        guard modeChoice.isRound, scorecardOpen, !rolling, !menuOpen, !profileOpen, !selecting, let r = round,
              let card = scorecardModel else { return nil }
        let g = group
        var s = ScorecardScreen(card: card, courseName: r.course.name, stimpFt: r.green.stimpFt,
                                gimmeFt: Units.feet(fromMeters: r.gimmeM), maxStrokes: r.maxStrokes,
                                finished: g?.isFinished ?? r.isFinished, holeDone: g?.holeDone ?? r.holeDone,
                                headline: r.holeDone ? lastGreenHeadline : "",
                                headlineColor: lastGreenPutt.map(Self.greenResultColor) ?? .white,
                                summary: liveSummary, statsTab: statsTab, playerName: roundPlayerName)
        s.players = groupCards.map { ScorecardScreen.PlayerCard(name: $0.name, card: $0.card) }
        s.upIndex = g?.current ?? 0
        return s
    }

    var scorecardActions: ScorecardActions {
        ScorecardActions(next: { [weak self] in self?.skip() },
                         playAgain: { [weak self] in self?.playAgain() },
                         showStats: { [weak self] on in self?.statsTab = on },
                         close: { [weak self] in self?.scorecardOpen = false })
    }

    var numbers: NumbersModel? {
        guard numbersOpen, !menuOpen, !profileOpen, !rolling else { return nil }
        let h = shotHistory
        guard !h.isEmpty else { return nil }
        let title: String
        if modeChoice.isRound, let r = round { title = r.course.name + " · hole \(r.holeIndex + 1)" } else { title = "Practice" }
        return NumbersModel(history: h, title: title)
    }

    var numbersActions: NumbersActions {
        let card: (() -> Void)? = modeChoice.isRound ? { [weak self] in
            self?.numbersOpen = false
            self?.scorecardOpen = true
        } : nil
        return NumbersActions(replay: { [weak self] in self?.replayLast() }, scorecard: card,
                              close: { [weak self] in self?.numbersOpen = false })
    }

    var courseSelectActions: CourseSelectActions {
        CourseSelectActions(pickCourse: { [weak self] i in self?.selectCourse(i) },
                            hole: { [weak self] left in self?.arrow(left: left) },
                            start: { [weak self] in self?.startRound() },
                            menu: { [weak self] in self?.openMenu() },
                            stimp: { [weak self] d in
                                guard let self else { return }
                                self.setStimp(self.stimpFt + d)
                            },
                            seat: { [weak self] i in self?.cycleSeat(i) })
    }
}

extension RoundHUDModel {
    @MainActor static func make(round r: Round, map: SlopeMap?, image: CGImage?, pinPoint: CGPoint?, rolling: Bool,
                     lastHeadline: String, showHeadline: Bool, status: String, statusColor: Color, notice: String?,
                     gridOn: Bool, soundOn: Bool) -> RoundHUDModel {
        let card = r.scorecard
        let here: [GreenPutt] = r.putts.filter { $0.holeIndex == r.holeIndex }
        // Once the hole is over the ball is in the cup: show the hole as it played from the start
        // (build 45 showed "0 in").
        let from: Vec2 = r.holeDone ? r.hole.start : r.ball
        let distance: Double = (r.cup - from).length
        let rise: Double = r.green.rise(from: from, to: r.cup)
        let playsLike: Double = FeelDistance.playsLikeM(pathM: distance, riseM: rise, stimpFt: r.green.stimpFt)
        let last: GreenPutt? = r.putts.last
        var m = RoundHUDModel(
            hole: r.holeIndex + 1, courseName: r.course.name, par: r.hole.par, distanceM: distance,
            playsLikeM: playsLike, riseM: rise, aimOffsetM: r.holeDone ? 0 : r.aimOffsetM,
            puttNumber: (r.strokes.last ?? 0) + (r.holeDone ? 0 : 1), toPar: r.toPar, played: card.count,
            stimpFt: r.green.stimpFt, gimmeFt: Units.feet(fromMeters: r.gimmeM),
            last: last.map(ShotNumbers.init(green:)), lastHeadline: lastHeadline,
            lastColor: last.map(PlayController.greenResultColor) ?? .white, showHeadline: showHeadline,
            status: status, statusColor: statusColor, notice: notice,
            pinPoint: rolling ? nil : pinPoint, slope: LieSlope(green: r.green, ball: r.ball, cup: r.cup),
            mapImage: image, mapBall: nil, mapCup: nil, mapAim: nil, mapPaths: [],
            gridOn: gridOn, soundOn: soundOn)
        if let map {
            let n = Double(map.size)
            let f = { (p: Vec2) -> CGPoint in
                let q = map.pixel(of: p)
                return CGPoint(x: q.x / n, y: q.y / n)
            }
            m.mapBall = rolling ? nil : f(r.ball)
            m.mapCup = f(r.cup)
            m.mapAim = r.holeDone || rolling ? nil : f(r.aimPoint)
            m.mapPaths = here.map { p in
                let s = p.roll.samples
                let step = max(1, s.count / 60)
                var pts: [CGPoint] = stride(from: 0, to: s.count, by: step).map { f(s[$0].position) }
                pts.append(f(p.holed ? p.cup : p.roll.finalPosition))
                return pts
            }
        }
        return m
    }
}
