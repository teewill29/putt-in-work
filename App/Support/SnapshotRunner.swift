import AppKit
import PuttCore
import SwiftUI

/// `Putt In Work --snapshots DIR` renders the TV's green to PNGs and quits. The CI runs it after
/// each Mac build and uploads the images, so the look can be checked without the owner's TV.
@MainActor
enum SnapshotRunner {
    static func runIfAsked() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var log: [String] = []
        /// Logged as it happens (stderr and log.txt), so a hang shows where it stopped.
        func note(_ line: String) {
            log.append(line)
            FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
            try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        }
        let r = SceneKitGreen()
        r.animatesCamera = false

        func save(_ name: String, size: CGSize = CGSize(width: 1920, height: 1080), jpeg: Bool = false) {
            FileHandle.standardError.write("drawing \(name)\n".data(using: .utf8)!)
            let (img, how) = r.snapshot(size: size)
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
                                  : rep.representation(using: .png, properties: [:]) else {
                note("\(name): failed (\(how))")
                return
            }
            do {
                try data.write(to: dir.appendingPathComponent(name + (jpeg ? ".jpg" : ".png")))
                note("\(name): ok (\(how))")
            } catch {
                note("\(name): write failed \(error)")
            }
        }

        // Drill: flat practice green, 10 ft, then a climb rung with its zone ring.
        let ten = Units.meters(fromFeet: 10)
        r.load(green: PlayController.practiceGreen, id: "practice")
        r.place(ball: .zero, cup: Vec2(ten, 0), aim: Vec2(ten, 0))
        save("drill-10ft")
        let thirty = Units.meters(fromFeet: 30)
        r.zoneRadiusM = DistanceDrill.climbZoneM(forDistanceM: thirty)
        r.place(ball: .zero, cup: Vec2(thirty, 0), aim: Vec2(thirty, 0))
        save("climb-30ft")

        /// The green as it is now with a SwiftUI TV screen over it, as a JPEG.
        func composite(_ name: String, _ view: AnyView) {
            FileHandle.standardError.write("drawing \(name)\n".data(using: .utf8)!)
            let (scene, how) = r.snapshot(size: CGSize(width: 1920, height: 1080))
            // Drawn through AppKit, not ImageRenderer: ImageRenderer's Metal path aborts on CI's
            // virtual GPU running the x86_64 build ("Target device architecture is nil", build 45).
            let host = NSHostingView(rootView: view.frame(width: 1920, height: 1080))
            host.frame = NSRect(x: 0, y: 0, width: 1920, height: 1080)
            host.layoutSubtreeIfNeeded()
            var overlay: NSImage?
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let img = NSImage(size: host.bounds.size)
                img.addRepresentation(rep)
                overlay = img
            }
            guard let scene, let overlay else {
                note("\(name): failed (\(how), overlay \(overlay == nil ? "missing" : "ok"))")
                return
            }
            let out = NSImage(size: NSSize(width: 1920, height: 1080))
            out.lockFocus()
            scene.draw(in: NSRect(x: 0, y: 0, width: 1920, height: 1080))
            overlay.draw(in: NSRect(x: 0, y: 0, width: 1920, height: 1080))
            out.unlockFocus()
            if let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
                try? jpg.write(to: dir.appendingPathComponent(name + ".jpg"))
                note("\(name): ok (\(how))")
            } else {
                note("\(name): could not encode")
            }
            // Keep the log on disk as we go, so a crash still leaves it.
            try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        }

        // Every hole of every saved course: the player's view (grid on, 2 ft gimme ring) and from above.
        let small = CGSize(width: 960, height: 540)
        for (ci, entry) in PlayController.courses.enumerated() {
            guard let data = try? Data(contentsOf: entry.url), let course = try? Course.decoded(data) else {
                note("\(entry.name): could not load")
                continue
            }
            for (hi, hole) in course.holes.enumerated() {
                let g = course.green(for: hole)
                let cup = g.cups[hole.cupIndex]
                let tag = String(format: "c%d-%@-h%02d", ci + 1, entry.name.lowercased().replacingOccurrences(of: " ", with: "-"), hi + 1)
                r.zoneRadiusM = Units.meters(fromFeet: 2)
                r.load(green: g, id: tag)
                r.slopeGridVisible = true
                r.place(ball: hole.start, cup: cup, aim: cup)
                save(tag, size: small, jpeg: true)
                if hi == 0 {
                    r.slopeGridVisible = false
                    save(tag + "-nogrid", size: small, jpeg: true)
                    r.slopeGridVisible = true
                }
                r.lookTopDown()
                save(tag + "-top", size: small, jpeg: true)
                var line = String(format: "%@ hole %d: %.1f ft, rise %.1f in, par %d", entry.name, hi + 1,
                                  Units.feet(fromMeters: (cup - hole.start).length),
                                  Units.inches(fromMeters: g.rise(from: hole.start, to: cup)), hole.par)
                // The read trainer's answer for this putt (stimp 10, 1 ft past), as a sanity check.
                if hi < 3, let read = ReadSolver.solve(green: g, ball: hole.start, cup: cup) {
                    line += String(format: " · read: plays like %.1f ft, aim %.1f in %@", Units.feet(fromMeters: read.feelM),
                                   Units.inches(fromMeters: abs(read.aimOffsetM)), read.aimOffsetM >= 0 ? "left" : "right")
                }
                note(line)
            }
        }
        // The TV screens last: the green shots are already saved if drawing SwiftUI fails here.
        try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        // Course select (TV screen with its SwiftUI layer composited over the aerial), hole 1 of each course.
        for (ci, entry) in PlayController.courses.enumerated() {
            guard let data = try? Data(contentsOf: entry.url), let course = try? Course.decoded(data),
                  let h = course.holes.first else { continue }
            let g = course.green(for: h)
            let cup = g.cups[h.cupIndex]
            // The id the app uses on course select, so the course's own setting is behind it.
            r.load(green: g, id: "course-\(course.name)-\(course.seed)-0")
            r.showOverview(ball: h.start, cup: cup)
            var model = CourseSelectModel.make(course: course, names: PlayController.courses.map(\.name), index: ci, hole: 0,
                                               stimpFt: 10, gimmeFt: 2,
                                               ballPoint: r.screenPoint(of: h.start, aspect: 16.0 / 9.0),
                                               cupPoint: r.screenPoint(of: cup, aspect: 16.0 / 9.0), loading: false)
            if ci == 0 { model.players = ["Player 1", "Player 2", "Guest 3", nil] }
            composite("select-" + entry.name.lowercased().replacingOccurrences(of: " ", with: "-"), AnyView(CourseSelectView(model: model)))
        }

        // Main menu, in-play screen, scorecard (mid-round, final, statistics) and numbers, over Ridge,
        // from a scripted round: each putt is the solved read hit a little firm or soft.
        if let entry = PlayController.courses.first, let data = try? Data(contentsOf: entry.url),
           var course = try? Course.decoded(data), let h0 = course.holes.first {
            course.stimpFt = 10
            let names = PlayController.courses.map(\.name)
            let g0 = course.green(for: h0)
            r.zoneRadiusM = nil
            r.load(green: g0, id: "menu")
            r.showOverview(ball: h0.start, cup: g0.cups[h0.cupIndex])
            composite("screen-menu", AnyView(MainMenuView(m: MainMenuModel(selected: 0, matCheckedAt: nil, launchedAt: Date(),
                                                                          roundInProgress: nil, courseNames: names))))
            composite("screen-menu-setup", AnyView(MainMenuView(m: MainMenuModel(selected: 5, matCheckedAt: Date(),
                                                                                launchedAt: Date().addingTimeInterval(-600),
                                                                                roundInProgress: "Ridge · thru 5", courseNames: names,
                                                                                playerName: "Player 1", playerCount: 2))))
            var round = Round(course: course)
            round.gimmeM = Units.meters(fromFeet: 2)
            let factors: [Double] = [0.97, 1.2, 0.8, 1.0, 1.08, 0.7, 1.0, 1.3, 0.95, 0.9, 1.0, 0.85]
            var shot = 0
            var lastHeadline = ""
            func putt() {
                let read = ReadSolver.solve(green: round.green, ball: round.ball, cup: round.cup)
                let f = factors[shot % factors.count]
                shot += 1
                let dir: Double = read?.directionRad ?? round.aimRad
                round.aimPoint = round.ball + Vec2.unit(angleRad: dir)
                let v: Double = (read?.launchSpeedMps ?? 1.0) * f
                if let p = round.play(rollOutSpeedMps: v, launchSpeedMps: v * 1.25, startLineRad: 0) {
                    lastHeadline = p.holed ? "Holed!" : (p.gimme ? "Gimme" : PlayController.lengthText(p.leaveM) + " away")
                }
            }
            func finishHole() { while !round.holeDone { putt() } }
            for _ in 0..<5 { finishHole(); round.nextHole() }
            finishHole()  // hole 6 done: the scorecard pops up
            let distances = course.firstPuttDistancesM()
            func card(stats: Bool) -> AnyView {
                AnyView(ScorecardView(s: ScorecardScreen(card: Scorecard(round: round, distancesM: distances),
                                                         courseName: course.name, stimpFt: 10, gimmeFt: 2, maxStrokes: round.maxStrokes,
                                                         finished: round.isFinished, holeDone: round.holeDone,
                                                         headline: round.isFinished ? "" : lastHeadline, headlineColor: .green,
                                                         summary: RoundSummary(round: round), statsTab: stats,
                                                         playerName: "Player 1")))
            }
            r.load(green: round.green, id: "round-6")
            r.place(ball: round.ball, cup: round.cup, aim: round.cup)
            composite("screen-scorecard-thru6", card(stats: false))
            // Three players (build 84): the same card with a stroke here and there.
            let base = Scorecard(round: round, distancesM: distances)
            func varied(_ d: [Int]) -> Scorecard {
                var c = base
                for (j, x) in d.enumerated() where j < c.holes.count {
                    if let st = c.holes[j].strokes { c.holes[j].strokes = max(1, st + x); c.holes[j].gimme = false; c.holes[j].pickedUp = false }
                }
                return c
            }
            var group = ScorecardScreen(card: base, courseName: course.name, stimpFt: 10, gimmeFt: 2, maxStrokes: round.maxStrokes,
                                        finished: false, holeDone: true, headline: lastHeadline, headlineColor: .green,
                                        summary: RoundSummary(round: round), statsTab: false, playerName: "Player 1")
            group.players = [.init(name: "Player 1", card: base), .init(name: "Player 2", card: varied([1, 0, -1, 1, 0, 2])),
                             .init(name: "Guest 3", card: varied([0, 1, 1, 0, 1, 0]))]
            group.upIndex = 1
            composite("screen-scorecard-group", AnyView(ScorecardView(s: group)))
            round.nextHole()
            putt()  // hole 7, first putt: the in-play screen shows it
            r.zoneRadiusM = round.gimmeM
            r.load(green: round.green, id: "round-7")
            r.slopeGridVisible = true
            r.place(ball: round.ball, cup: round.cup, aim: round.aimPoint)
            let map = SlopeMap.make(green: round.green, ball: round.ball, cup: round.cup)
            var hud = RoundHUDModel.make(round: round, map: map, image: SlopeMapImage.make(map),
                                         pinPoint: r.screenPoint(of: round.cup, aspect: 16.0 / 9.0), rolling: false,
                                         lastHeadline: lastHeadline, showHeadline: !round.holeDone, status: "Ready",
                                         statusColor: .green, notice: nil, gridOn: true, soundOn: true)
            hud.playerName = "Player 1"
            composite("screen-play", AnyView(RoundHUD(m: hud)))
            hud.standings = "Player 1 +1 · Player 2 E · Guest 3 +3"
            composite("screen-play-group", AnyView(RoundHUD(m: hud)))
            let history = round.putts.map(ShotNumbers.init(green:))
            composite("screen-numbers", AnyView(NumbersView(m: NumbersModel(history: history, title: course.name + " · hole 7"))))
            finishHole()
            while !round.isFinished { round.nextHole(); finishHole() }
            composite("screen-scorecard-final", card(stats: false))
            composite("screen-statistics", card(stats: true))
            let sum = RoundSummary(round: round)
            note(String(format: "scripted round: %d putts, %+d, SG %+.1f, 3-putts %d", sum.strokes, round.toPar,
                              sum.strokesGained, sum.threePutts))

            // Stats screen: the scripted round as a player's history (seven rounds, a stroke or two apart).
            let me = Player(name: "Player 1"), bro = Player(name: "Player 2")
            var rounds: [RoundRecord] = []
            for i in 0..<7 {
                var rec = RoundRecord(round: round, distancesM: distances, id: UUID(), playerID: me.id,
                                      startedAt: Date().addingTimeInterval(Double(i - 7) * 86_400 * 2))
                for (j, d) in [1, -1, 2, 0, -2, 1, -1].enumerated() where (i + j) % 3 == 0 {
                    if let s = rec.holes[j].strokes { rec.holes[j].strokes = max(1, s + d) }
                }
                rounds.append(rec)
            }
            let records: [PuttRecord] = round.putts.map { p in
                PuttRecord(green: p, hole: p.holeIndex + 1, green: course.green(for: course.holes[p.holeIndex]), aimOffsetM: 0)
            }
            let playerHistory = PlayerHistory(rounds: rounds)
            func profile(_ putting: Bool) -> AnyView {
                AnyView(ProfileView(m: ProfileScreenModel(players: [me, bro], putterNames: ["Ping Anser PLD", "Putter 1"],
                                                          putterNote: "Learned from 14 putts · rolls at 0.69 of skid speed, skids at 3.8 m/s²",
                                                          highlighted: 0, currentID: me.id,
                                                          putting: putting, filterLabel: ProfileFilter.all[0].label,
                                                          history: playerHistory, stats: PuttStats(records: records))))
            }
            composite("screen-stats-progress", profile(false))
            composite("screen-stats-putting", profile(true))
            composite("screen-stats-export", AnyView(ZStack {
                profile(true)
                ExportView(m: ExportScreenModel(player: "Player 1", kind: .round, allLine: "All putts · 412",
                                                dayLine: "Dec 21, 2026 · 38 putts",
                                                roundLine: "Texas Star · Dec 21, 7:40 PM · +2 thru 18 · 31 putts",
                                                result: "Saved 31 putts to Downloads › Putt In Work › Player 1 Texas Star 2026-12-21 19.40.csv",
                                                loading: false))
            }))
        }

        // Games: the setup screen and each game part-way through.
        let p1 = Player(name: "Player 1"), p2 = Player(name: "Player 2"), p3 = Player(name: "Player 3")
        func game(_ name: String, _ g: GameState) {
            var g = g
            g.aim = g.defaultAim
            PlayController.dress(r, for: g)
            let pin = r.screenPoint(of: g.aim, heightM: SceneKitGreen.aimPoleM, aspect: 16.0 / 9.0)
            let m = GameHUDModel.make(g, rolling: false, status: "Ready: putt", statusColor: .green, notice: nil,
                                      gridOn: true, soundOn: true, pinPoint: g.picking ? nil : pin)
            composite(name, AnyView(GameHUDView(m: m)))
        }
        func state(_ kind: GameKind, _ players: [Player], _ ft: Double = 10) -> GameState {
            GameState(kind: kind, players: players, distanceFt: ft, stimpFt: 10, aim: .zero)
        }
        r.load(green: PlayController.practiceGreen, id: GameState.practiceGreenID)
        r.showOverview(ball: .zero, cup: Vec2(Units.meters(fromFeet: 15), 0))
        composite("game-setup", AnyView(GameSetupView(m: GameSetupModel(
            kinds: GameKind.allCases, kind: .darts,
            rows: [.init(label: "Game", value: "Darts"), .init(label: "Player 1", value: "Player 1"),
                   .init(label: "Player 2", value: "Player 2"), .init(label: "Player 3", value: "—"),
                   .init(label: "Player 4", value: "—"),
                   .init(label: "Game", value: "301"), .init(label: "Finish", value: "Any exact finish"),
                   .init(label: "", value: "", isStart: true)],
            selected: 4, problem: nil))))

        var circles = state(.circles, [p1])
        var cg = CirclesGame()
        for (holed, leaveFt) in [(false, 0.8), (true, 0.0), (false, 2.5), (false, 4.0)] {
            _ = cg.record(holed: holed, leaveM: Units.meters(fromFeet: leaveFt))
        }
        circles.circles = cg
        circles.headline = "Inside 3 ft: 2 points"
        game("game-circles", circles)

        var atw = state(.aroundTheWorld, [p1])
        var a = AroundTheWorld(green: AroundTheWorld.makeGreen(seed: 1, stimpFt: 10), startRing: 1, missRestartsGame: false)
        for _ in 0..<3 { _ = a.record(holed: true) }
        atw.atw = a
        atw.headline = "Holed: 3 of 6 at 10 ft"
        game("game-atw", atw)

        var ttt = state(.ticTacToe, [p1, p2])
        var t = TicTacToe(nearFt: 10, squareFt: 2)
        for sq in [4, 0, 2] { _ = t.play(restingAt: t.center(of: sq)) }
        ttt.ttt = t
        ttt.headline = "X takes the far right square"
        game("game-tictactoe", ttt)

        var pong = state(.cupPong, [p1, p2])
        var cp = CupPong(frontFt: 10)
        _ = cp.play(holedCup: 0)
        _ = cp.play(holedCup: nil)
        _ = cp.play(holedCup: 3)
        pong.pong = cp
        pong.headline = "Player 2 sinks one"
        game("game-cuppong", pong)

        var darts = state(.darts, [p1, p2, p3], Dartboard.centerFt)
        var d = DartsGame(players: 3, start: 301, doubleOut: false)
        let ring = (d.board.trebleInnerM + d.board.trebleOuterM) / 2
        for spot in [d.board.spot(20, ring: ring), d.board.spot(1, ring: 0.5), d.board.spot(5, ring: 0.6),
                     d.board.spot(19, ring: ring)] {
            _ = d.play(restingAt: spot, holed: false)
        }
        darts.darts = d
        darts.headline = "T19: 57"
        game("game-darts", darts)

        var land = state(.landGrab, [p1, p2])
        var l = LandGrab(nearFt: 10, squareFt: 2)
        var rng = SplitMix64(seed: 3)
        l.deal(rng: &rng)
        land.land = l
        game("game-landgrab", land)

        try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        print(log.joined(separator: "\n"))
        return true
    }
}
