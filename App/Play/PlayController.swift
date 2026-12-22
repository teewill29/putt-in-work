import AppKit
import PuttCore
import SwiftUI

/// What the TV shows: the distance drill (fixed, ladder, climb, random) on a flat practice green,
/// or an 18-hole round on generated sloped greens (SPEC.md Phase 2). Shots and the tracker's state
/// come from the putt test session, which keeps doing everything else on the Mac.
@MainActor
final class PlayController: ObservableObject {
    enum ModeChoice: String, CaseIterable, Identifiable {
        case fixed = "Same distance"
        case climb = "Climb the ladder"
        case ladder = "Ladder 3–30 ft"
        case random = "Random 5–25 ft"
        case round = "18 holes"
        case read = "Read"
        var id: String { rawValue }
        var isRound: Bool { self == .round }
        /// Modes on sloped greens with an aim marker (not the flat drill).
        var isGreen: Bool { self == .round || self == .read }
    }

    @Published var modeChoice: ModeChoice = .fixed { didSet { if modeChoice != oldValue { applyMode() } } }
    @Published private(set) var holeTargetM: Double
    @Published private(set) var stimpFt: Double
    @Published private(set) var lastPutt: DrillPutt?
    @Published var lastGreenPutt: GreenPutt?
    /// The round's result headline, worked out when the putt was played (the hole may have moved on since).
    @Published var lastGreenHeadline = ""
    @Published var rejection: String?
    @Published var rolling = false
    @Published private(set) var trackerState: BallTracker.State?
    @Published private(set) var stats: DrillStats?
    @Published private(set) var isOpen = false
    @Published private(set) var screenNote = ""
    /// The round: one per player, all on the same course (build 84: up to 4 players, putting out in turn).
    @Published var group: RoundGroup?
    /// The round of the player who's up.
    private(set) var round: Round? {
        get { group?.currentRound }
        set { if let newValue { group?.currentRound = newValue } else { group = nil } }
    }
    @Published private(set) var preparing: String?
    @Published private(set) var climbCleared: Int?
    @Published private(set) var climbBest: Int?
    @Published var saveNote: String?
    /// Which course 18 holes plays: an index into `courses`, or `courses.count` for a new random one.
    @Published var courseIndex = 0 {
        didSet {
            guard courseIndex != oldValue else { return }
            UserDefaults.standard.set(courseIndex, forKey: "round.course")
            // A different course goes back to course select (the round in progress ends).
            if modeChoice.isRound, !selectingCourseChange { enterCourseSelect() }
        }
    }
    /// Gimme circle radius in feet, 0 = off (owner: settable 1–10 ft).
    @Published var gimmeFt: Double = 2 {
        didSet {
            UserDefaults.standard.set(gimmeFt, forKey: "round.gimmeFt")
            group?.setGimme(Units.meters(fromFeet: gimmeFt))
            if modeChoice.isRound, !rolling { renderer?.zoneRadiusM = gimmeFt > 0 ? Units.meters(fromFeet: gimmeFt) : nil }
        }
    }
    @Published private(set) var summary: RoundSummary?
    // Course select.
    @Published private(set) var selecting = false
    @Published private(set) var previewHole = 0
    @Published private(set) var selectMarkers: (ball: CGPoint, cup: CGPoint)?
    @Published private(set) var savedCourses: [Course]?
    @Published private(set) var loadingCourses = false
    private var selectingCourseChange = false
    // Read trainer.
    @Published private(set) var quiz = ReadQuiz()
    @Published private(set) var readPutt: ReadQuiz.Putt?
    /// The golfer's read: feel distance (↑/↓) and aim point (←/→ or click).
    @Published private(set) var readFeelM = 0.0
    @Published private(set) var readAim = Vec2.zero
    /// Set once the read is locked in (Return, or a putt): the right answer is showing.
    @Published private(set) var readAnswer: ReadQuiz.Answer?
    private var quizCourses: [Course]?
    private var quizRng = SplitMix64(seed: UInt64(Date().timeIntervalSince1970))
    private var clickTarget: ClickTarget?
    /// Clickable areas of the TV overlay (top-left origin): clicks there don't aim.
    var hudClickRects: [CGRect] = []

    // MARK: TV screens (owner's design references, docs/DESIGN.md)

    // MARK: Players (owner, Dec 17 2026: him and his brother, each with his own saved history)

    @Published var roster: PlayerRoster
    /// What went wrong saving players or rounds, for the Mac panel.
    @Published var playerNote: String?
    /// Stats screen (main menu → Stats): players down the left, their progress and putting.
    @Published var profileOpen = false
    /// Player highlighted on the stats screen.
    @Published var profileIndex = 0
    /// Putting tab (by distance) rather than Progress (rounds).
    @Published var profilePutting = false
    /// Index into `ProfileFilter.all` (period and rounds or practice).
    @Published var profileFilter = 0
    /// Rounds and putts read from disk for the stats screen, per player.
    @Published var profileData: [UUID: PlayerData] = [:]
    /// Games (Circles, Around the World, tic-tac-toe, cup pong, darts): the TV's setup screen, and
    /// the game being played (it takes over the green until it ends or another mode is picked).
    @Published var gameSetupOpen = false
    @Published var gameSetup = GameSetup()
    @Published var game: GameState?
    /// The round's players, in seat order (the same order as `group.rounds`).
    var roundSeats: [RoundSeat] = []
    var roundStartedAt = Date()
    /// Who's picked for the next round on course select: seat 0 always someone, nil = empty.
    @Published var roundLineup: [UUID?] = [nil, nil, nil, nil]
    /// "Ryan, you're up": shown on the green until that player putts.
    @Published var turnNote: String?
    /// Quit asked, waiting for Return (quit, nothing saved) or Esc (keep playing).
    enum QuitKind { case round, game }
    @Published var quitConfirm: QuitKind?
    /// The Stats screen's CSV export box (ExportScreens.swift).
    @Published var exportPicker: ExportPicker?
    /// Adding / renaming / removing a player on the TV.
    @Published var playerEdit: PlayerEdit?
    /// Putters and who putts with which (build 82).
    @Published var rack: PutterRack = PutterStore.load()
    /// The putter check (tape readings on the mat), when open.
    @Published var putterCheck: PutterCheck?
    /// Who gets the putter being added.
    var putterEditPlayer: UUID?
    /// Tells the camera which putter is in play: its name for the shot bundles and its launch
    /// profile for the fit.
    var onPutter: ((String, LaunchProfile) -> Void)? { didSet { applyPutter() } }

    /// Main menu: Play, Practice, Read, Stats, Setup.
    @Published var menuOpen = false
    @Published private(set) var menuIndex = 0
    /// The scorecard pops up after every hole; also opened from the toolbar or with S.
    @Published var scorecardOpen = false
    /// Statistics tab of the scorecard (strokes gained, 3-putts…): never shown unless asked for.
    @Published var statsTab = false
    /// Shot numbers screen: last putt's tiles with the session's average and spread.
    @Published var numbersOpen = false
    /// First-putt distance of every hole of the round (for the scorecard).
    @Published private(set) var holeDistancesM: [Double] = []
    /// The cup on screen (fractions of the view, 0,0 top left) for the distance marker over the pin.
    @Published private(set) var pinPoint: CGPoint?
    /// Slope heat map of the hole being played, turned so the putt runs up.
    @Published var slopeMap: SlopeMap?
    @Published var slopeImage: CGImage?
    /// When the mat's marks were last set or checked (Setup card).
    @Published private(set) var matCheckedAt: Date?
    /// Set by the putt test: closes the camera here and opens Mat setup (Setup card).
    var onSetup: (() -> Void)?
    /// Set by the putt test: when the mat marks were last set.
    var setupStatus: (() -> Date?)?
    /// App start: marks set since then count as today's check.
    static let launchedAt = Date()

    /// Saved courses shipped in the app (App/Courses/*.json), in file-name order.
    static let courses: [(name: String, url: URL)] = {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.first?.isNumber == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return urls.map { u in
            let stem = u.deletingPathExtension().lastPathComponent
            // "5-texas-star" -> "Texas Star": the number sorts, each word is capitalized.
            let name = stem.split(separator: "-", maxSplits: 1).last.map { rest in
                rest.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            } ?? stem
            return (name, u)
        }
    }()

    @Published var soundOn = !UserDefaults.standard.bool(forKey: "sound.muted") { didSet { SoundBoard.shared.muted = !soundOn } }
    @Published var soundVolume = UserDefaults.standard.object(forKey: "sound.volume") as? Double ?? 0.8 { didSet { SoundBoard.shared.volume = Float(soundVolume) } }
    @Published var gridVisible = true { didSet { renderer?.slopeGridVisible = gridVisible; UserDefaults.standard.set(!gridVisible, forKey: "play.gridHidden") } }

    private var drill: DistanceDrill
    private(set) var renderer: GreenRenderer?
    private(set) var window: NSWindow?
    var resetPending = false
    var store: SessionStore
    private var heartbeat: Timer?

    init() {
        let d = UserDefaults.standard
        let fixedFt = d.double(forKey: "drill.fixedFt") > 0 ? d.double(forKey: "drill.fixedFt") : 10
        let stimp = d.double(forKey: "drill.stimpFt") > 0 ? d.double(forKey: "drill.stimpFt") : 10
        drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: fixedFt)), stimpFt: stimp,
                              seed: UInt64(Date().timeIntervalSince1970))
        stimpFt = stimp
        holeTargetM = drill.currentTargetM
        climbBest = d.integer(forKey: "drill.climbBest") > 0 ? d.integer(forKey: "drill.climbBest") : nil
        gridVisible = !d.bool(forKey: "play.gridHidden")
        if d.object(forKey: "round.gimmeFt") != nil { gimmeFt = min(10, max(0, d.double(forKey: "round.gimmeFt"))) }
        courseIndex = min(max(0, d.integer(forKey: "round.course")), Self.courses.count)
        let roster = PlayerStore.loadRoster()
        self.roster = roster
        store = SessionStore(folder: PlayerStore.sessions(roster.currentID))
        store.putterName = rack.putter(for: roster.currentID).name
    }

    // MARK: Window

    func openTV() {
        guard window == nil else { window?.orderFront(nil); return }
        let r = SceneKitGreen()
        r.slopeGridVisible = gridVisible
        renderer = r
        let w: NSWindow
        if let tv = Displays.external {
            w = TVWindow(contentRect: tv.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.setFrame(tv.frame, display: false)
            w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            screenNote = "On \(tv.localizedName)."
        } else {
            let main = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            w = NSWindow(contentRect: NSRect(x: main.minX + 40, y: main.minY + 40, width: 1280, height: 720),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Putt In Work: green"
            screenNote = "No TV found: the green opened in a window. Plug in the TV and open it again to go full screen there."
        }
        w.isReleasedWhenClosed = false
        w.backgroundColor = .black
        let container = NSView(frame: NSRect(origin: .zero, size: w.frame.size))
        container.wantsLayer = true
        r.view.frame = container.bounds
        r.view.autoresizingMask = [.width, .height]
        container.addSubview(r.view)
        let hud = TVHostingView(rootView: TVHUD(play: self))
        hud.frame = container.bounds
        hud.autoresizingMask = [.width, .height]
        container.addSubview(hud)
        let target = ClickTarget { [weak self, weak container] p in
            guard let container else { return }
            self?.clicked(atContainerPoint: p, in: container)
        }
        let click = NSClickGestureRecognizer(target: target, action: #selector(ClickTarget.fire(_:)))
        click.delaysPrimaryMouseButtonEvents = false  // buttons on the TV get their clicks too
        container.addGestureRecognizer(click)
        clickTarget = target
        w.contentView = container
        w.orderFront(nil)
        window = w
        isOpen = true
        SoundBoard.shared.start()
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tvLog("TV opened")
        openMenu()
    }

    /// Click to aim: a click on the green on the TV puts the aim marker there (round only).
    private func clicked(atContainerPoint p: CGPoint, in container: NSView) {
        // A click on a TV button is only that button's.
        let top = CGPoint(x: p.x, y: container.bounds.height - p.y)
        if hudClickRects.contains(where: { $0.contains(top) }) { return }
        if game != nil, !menuOpen, !profileOpen, !gameSetupOpen {
            guard let rend = renderer else { return }
            let local = rend.view.convert(p, from: container)
            if let g = rend.greenPoint(atViewPoint: local) { gameClicked(at: g) }
            return
        }
        if modeChoice == .read {
            guard !rolling, readPutt != nil, readAnswer == nil, let rend = renderer else { return }
            let local = rend.view.convert(p, from: container)
            guard let g = rend.greenPoint(atViewPoint: local) else { return }
            readAim = g
            rend.setAim(g)
            return
        }
        guard modeChoice.isRound, !rolling, var r = round, !r.holeDone, let rend = renderer else { return }
        let local = rend.view.convert(p, from: container)
        guard let g = rend.greenPoint(atViewPoint: local) else { return }
        r.aimPoint = g
        round = r
        rend.setAim(g)
        updateAimMarker()
    }

    func closeTV() {
        heartbeat?.invalidate()
        heartbeat = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        renderer = nil
        isOpen = false
        rolling = false
        screenNote = ""
        SoundBoard.shared.stop()
    }

    // MARK: Input from the tracker

    func trackerStateChanged(_ s: BallTracker.State) {
        let was = trackerState
        trackerState = s
        if was != s { tvLog("tracker \(was?.rawValue ?? "none") -> \(s.rawValue)") }
        if s == .ready, was != .ready { rejection = nil }
        // A new ball down after a putt: next hole, or the next putt from where the last one stopped.
        if s == .ready, was != .ready { nextPuttIfPending() }
    }

    private func nextPuttIfPending() {
        guard resetPending, !rolling, preparing == nil, trackerState == .ready else {
            if round?.holeDone == true {
                tvLog("next putt waits: pending \(resetPending) rolling \(rolling) preparing \(preparing ?? "-") tracker \(trackerState?.rawValue ?? "none")")
            }
            return
        }
        if game != nil { showCurrent(); return }
        if let g = group, modeChoice.isRound {
            if g.holeDone {
                if !g.isFinished { nextRoundHole() }
                return
            }
            // Away putts next: the turn passes unless the one who just putted is still farthest.
            if let n = g.nextUp, n != g.current { nextTurn(); return }
        }
        showCurrent()
    }

    func shot(_ report: ShotReport) {
        if putterCheck != nil { putterCheckShot(report); return }
        guard isOpen, !menuOpen, !profileOpen, let rend = renderer, preparing == nil else { return }
        numbersOpen = false
        guard let m = report.measurement else {
            rejection = report.rejection ?? "Re-hit: that putt couldn't be read."
            return
        }
        if rolling { return }
        rejection = nil
        if gameSetupOpen { return }
        takeMulliganSnapshot()
        if game != nil {
            gameShot(m, rend)
            return
        }
        if modeChoice == .read {
            readPutted(m, rend)
            return
        }
        SoundBoard.shared.strike(speedMps: m.speedMps)
        if modeChoice.isRound {
            guard var r = round else { return }
            if let g = group, resetPending, let n = g.nextUp, n != g.current {
                rejection = "Put the ball down again for \(seatName(n))'s putt (or press Return)."
                return
            }
            if r.holeDone {
                if group?.nextUp != nil {
                    rejection = "Put the ball down again for the next putt (or press Return)."
                } else {
                    rejection = group?.isFinished == true ? "Round over. Press Return for a new course." : "Hole done. Press Return for the next hole."
                }
                return
            }
            let aimOffset = r.aimOffsetM
            let green = r.green
            let hole = r.holeIndex + 1
            guard let p = r.play(m) else { return }
            turnNote = nil
            tvLog("putt on hole \(hole) by \(roundPlayerName): \(p.roll.outcome) · hole done \(r.holeDone)")
            round = r
            saveRoundRecords()
            let headline = greenResultText(p) + groupNextText
            rolling = true
            resetPending = true
            lastGreenPutt = nil
            let log = roundLogStore
            log?.add(PuttRecord(green: p, hole: hole, green: green, aimOffsetM: aimOffset))
            saveNote = log?.lastError
            if r.isFinished {
                let s = RoundSummary(round: r)
                summary = s
                log?.saveSummary(s, course: r.course.name)
            }
            SoundBoard.shared.roll(p.roll)
            rend.play(p.roll) { [weak self] in
                guard let self else { return }
                self.rolling = false
                self.tvLog("roll finished")
                self.lastGreenPutt = p
                self.lastGreenHeadline = headline
                if self.group?.holeDone == true {
                    self.scorecardOpen = true
                    self.statsTab = false
                }
                self.nextPuttIfPending()
            }
            return
        }
        let wasClimb = drill.climbRung != nil
        let putt = drill.play(m)
        store.add(PuttRecord(drill: putt, mode: modeName, stimpFt: stimpFt))
        saveNote = store.lastError
        climbCleared = nil
        if wasClimb, Self.climbJustCleared(drill), let s = drill.lastClimbScore {
            climbCleared = s
            if climbBest.map({ s < $0 }) ?? true {
                climbBest = s
                UserDefaults.standard.set(s, forKey: "drill.climbBest")
            }
        }
        rolling = true
        resetPending = true
        lastPutt = nil
        SoundBoard.shared.roll(putt.roll)
        rend.play(putt.roll) { [weak self] in
            guard let self else { return }
            self.rolling = false
            self.lastPutt = putt
            self.stats = self.drill.stats
            self.nextPuttIfPending()
        }
    }

    /// The climb just finished if the last putt was on the top rung and made the zone.
    private static func climbJustCleared(_ d: DistanceDrill) -> Bool {
        guard case .climb(let ds) = d.mode, let last = d.putts.last, let top = ds.last else { return false }
        return abs(last.targetM - top) < 1e-6 && DistanceDrill.inClimbZone(last)
    }

    // MARK: Controls (Mac panel and keys)

    /// Return / Page Down: next hole (drill: next target; round: next hole once this one is done).
    func skip() {
        guard !rolling, preparing == nil else { return }
        if menuOpen { pickMenu(menuIndex); return }
        if profileOpen { profileChoose(); return }
        if gameSetupOpen { gameSetupChoose(); return }
        if numbersOpen { numbersOpen = false; return }
        if game != nil { gameSkip(); return }
        if modeChoice == .read {
            if readPutt == nil || readAnswer != nil { nextReadPutt() } else { revealRead() }
            return
        }
        if modeChoice.isRound {
            if selecting { startRound(); return }
            guard let g = group else { enterCourseSelect(); return }
            if g.isFinished { enterCourseSelect(); return }
            if g.holeDone { nextRoundHole(); return }
            if let n = g.nextUp, n != g.current { nextTurn(); return }
            if resetPending { showCurrent() }
            return
        }
        if resetPending { showCurrent(); return }
        drill.advance()
        climbCleared = nil
        showCurrent()
    }

    /// Round: give up on this hole (scored as a pick-up) and go on.
    func pickUp() {
        guard modeChoice.isRound, !rolling, preparing == nil, var g = group, !g.currentRound.holeDone else { return }
        if g.playerCount == 1 { nextRoundHole(); return }
        // With others still to putt, only this player's hole ends.
        var r = g.currentRound
        r.pickUp()
        g.currentRound = r
        group = g
        saveRoundRecords()
        tvLog("\(roundPlayerName) picked up on hole \(r.holeIndex + 1)")
        lastGreenPutt = nil
        if g.holeDone {
            lastGreenHeadline = "Picked up"
            scorecardOpen = true
            statsTab = false
            showCurrent()
            resetPending = true
        } else {
            nextTurn()
        }
    }

    func changeTarget(byFt d: Double) {
        if menuOpen { return }
        if profileOpen { profileMove(by: d > 0 ? -1 : 1); return }
        if gameSetupOpen { gameSetupMove(by: d > 0 ? -1 : 1); return }
        if game != nil { gameUpDown(up: d > 0); return }
        if selecting {
            // ↑/↓ on course select: the next or previous course (the last entry is a new random one).
            let n = Self.courses.count + 1
            courseIndexQuietly((courseIndex + (d > 0 ? n - 1 : 1)) % n)
            return
        }
        if modeChoice == .read {
            guard readPutt != nil, readAnswer == nil, !rolling else { return }
            readFeelM = max(Units.meters(fromFeet: 1), readFeelM + Units.meters(fromFeet: d))
            return
        }
        guard case .fixed = drill.mode, !modeChoice.isRound, !rolling else { return }
        drill.nudgeFixedTarget(byM: Units.meters(fromFeet: d))
        UserDefaults.standard.set(Units.feet(fromMeters: drill.currentTargetM).rounded(), forKey: "drill.fixedFt")
        showCurrent()
    }

    var canChangeTarget: Bool { modeChoice == .fixed }
    /// Rounds: set on course select, before the round starts (owner: 8 to 13 and anything between).
    var canChangeStimp: Bool { !modeChoice.isRound || selecting }

    func changeStimp(by d: Double) { setStimp(stimpFt + d) }

    func setStimp(_ v: Double) {
        guard !rolling, canChangeStimp else { return }
        stimpFt = min(30, max(4, (v * 2).rounded() / 2))
        drill.stimpFt = stimpFt
        UserDefaults.standard.set(stimpFt, forKey: "drill.stimpFt")
        if modeChoice == .read { return }  // applies from the next read
        showCurrent()
    }

    /// ←/→: in a round, aim half a cup left or right; in the drill, green speed.
    func arrow(left: Bool) {
        if menuOpen {
            menuIndex = (menuIndex + (left ? MenuItem.allCases.count - 1 : 1)) % MenuItem.allCases.count
            return
        }
        if profileOpen { profileNextFilter(back: left); return }
        if gameSetupOpen { gameSetupChange(by: left ? -1 : 1); return }
        if game != nil { gameArrow(left: left); return }
        if selecting {
            let n = selectedCourse?.holes.count ?? 18
            previewHole = (previewHole + (left ? n - 1 : 1)) % n
            showCurrent()
            return
        }
        if modeChoice == .read {
            guard let p = readPutt, readAnswer == nil, !rolling else { return }
            let dir = (p.cup - p.ball).normalized
            readAim = readAim + Vec2(-dir.y, dir.x) * ((left ? 1 : -1) * Cup.radiusM)
            renderer?.setAim(readAim)
            return
        }
        if modeChoice.isRound {
            guard var r = round, !rolling, !r.holeDone else { return }
            r.moveAim(leftByM: (left ? 1 : -1) * Cup.radiusM)
            round = r
            renderer?.setAim(r.aimPoint)
            updateAimMarker()
        } else {
            changeStimp(by: left ? -0.5 : 0.5)
        }
    }

    func resetAim() {
        if game != nil { gameResetAim(); return }
        if modeChoice == .read {
            guard let p = readPutt, readAnswer == nil, !rolling else { return }
            readAim = p.cup
            renderer?.setAim(readAim)
            return
        }
        guard var r = round, modeChoice.isRound, !rolling else { return }
        r.resetAim()
        round = r
        renderer?.setAim(r.aimPoint)
        updateAimMarker()
    }

    func newSession() {
        drill.clearSession()
        stats = nil
        lastPutt = nil
        lastGreenPutt = nil
        rejection = nil
        climbCleared = nil
        store = SessionStore(folder: PlayerStore.sessions(roster.currentID))
        store.putterName = rack.putter(for: roster.currentID).name
        quiz = ReadQuiz()
        if modeChoice.isRound { startRound() } else if modeChoice == .read { nextReadPutt() } else { showCurrent() }
    }

    func openSessionsFolder() { store.openFolder() }

    // MARK: Mulligan (Cmd+M, owner Dec 17 2026: for misreads)

    /// Everything a putt changes, as it was just before the last one.
    private struct MulliganSnapshot {
        var group: RoundGroup?
        var summary: RoundSummary?
        var drill: DistanceDrill
        var stats: DrillStats?
        var climbCleared: Int?
        var lastPutt: DrillPutt?
        var lastGreenPutt: GreenPutt?
        var lastGreenHeadline: String
        var quiz: ReadQuiz
        var readAnswer: ReadQuiz.Answer?
        var game: GameState?
        var store: SessionStore?
        var puttsSaved: Int
        var readsSaved: Int
    }
    private var mulliganSnapshot: MulliganSnapshot?
    /// Counts putts played on the TV (the putt test window flags the matching shot bundle).
    private(set) var puttsPlayed = 0

    private func takeMulliganSnapshot() {
        let st: SessionStore? = modeChoice.isRound && game == nil ? roundLogStore : store
        mulliganSnapshot = MulliganSnapshot(group: group, summary: summary, drill: drill, stats: stats,
                                            climbCleared: climbCleared, lastPutt: lastPutt, lastGreenPutt: lastGreenPutt,
                                            lastGreenHeadline: lastGreenHeadline, quiz: quiz, readAnswer: readAnswer,
                                            game: game, store: st, puttsSaved: st?.records.count ?? 0,
                                            readsSaved: st?.reads.count ?? 0)
        puttsPlayed += 1
    }

    var canMulligan: Bool { mulliganSnapshot != nil && !rolling }

    /// Takes the last putt back: the hole, drill, read or game is as it was before it, and the
    /// ball goes back to where it was played from. The putt stays in the session files (and its
    /// shot bundle on disk) flagged as a mulligan, so misreads can be diagnosed; stats skip it.
    /// True when a putt was taken back.
    @discardableResult
    func mulligan() -> Bool {
        guard isOpen, !rolling, let s = mulliganSnapshot else {
            if rolling { rejection = "Wait for the ball to stop, then Cmd+M." }
            return false
        }
        mulliganSnapshot = nil
        s.store?.markMulligan(puttsFrom: s.puttsSaved, readsFrom: s.readsSaved)
        saveNote = s.store?.lastError
        let turnBefore = group?.current
        group = s.group
        turnNote = nil
        summary = s.summary
        drill = s.drill
        stats = s.stats
        climbCleared = s.climbCleared
        lastPutt = s.lastPutt
        lastGreenPutt = s.lastGreenPutt
        lastGreenHeadline = ""
        quiz = s.quiz
        readAnswer = s.readAnswer
        if let g = s.game { restoreGame(g) } else if game != nil { game = nil }
        if group != nil {
            saveRoundRecords()
            if group?.current != turnBefore { applyPutter() }
        }
        scorecardOpen = false
        numbersOpen = false
        resetPending = false
        rejection = "Mulligan: that putt is taken back. Putt it again."
        showCurrent()
        return true
    }

    /// A different player: his own session files, and nothing carried over from the last one
    /// (the round in progress was saved for its player before this).
    func newPlayerSession() {
        drill.clearSession()
        stats = nil
        lastPutt = nil
        lastGreenPutt = nil
        lastGreenHeadline = ""
        rejection = nil
        climbCleared = nil
        group = nil
        roundSeats = []
        turnNote = nil
        summary = nil
        scorecardOpen = false
        statsTab = false
        readPutt = nil
        readAnswer = nil
        store = SessionStore(folder: PlayerStore.sessions(roster.currentID))
        store.putterName = rack.putter(for: roster.currentID).name
        quiz = ReadQuiz()
        applyPutter()
    }

    private func applyMode() {
        menuOpen = false
        profileOpen = false
        if game != nil || gameSetupOpen { endGame() }
        numbersOpen = false
        climbCleared = nil
        rejection = nil
        switch modeChoice {
        case .fixed:
            let ft = UserDefaults.standard.double(forKey: "drill.fixedFt")
            drill.mode = .fixed(distanceM: Units.meters(fromFeet: ft > 0 ? ft : 10))
        case .ladder:
            drill.mode = .standardLadder
        case .climb:
            drill.mode = .climbLadder
        case .random:
            drill.mode = .random(minM: Units.meters(fromFeet: 5), maxM: Units.meters(fromFeet: 25))
        case .round:
            if round == nil { enterCourseSelect(); applyPutter(); return }
        case .read:
            if readPutt == nil { nextReadPutt(); return }
        }
        applyPutter()
        if !rolling { showCurrent() }
    }

    // MARK: Round

    // MARK: Course select

    /// The round's opening screen (owner's reference): the course from the air, hole by hole.
    func enterCourseSelect() {
        menuOpen = false
        scorecardOpen = false
        statsTab = false
        numbersOpen = false
        holeDistancesM = []
        group = nil
        roundSeats = []
        turnNote = nil
        summary = nil
        lastGreenPutt = nil
        rejection = nil
        fixLineup()
        applyPutter()
        selecting = true
        previewHole = 0
        loadSavedCoursesIfNeeded()
        showCurrent()
    }

    /// The course shown on course select (nil while loading, or for a new random course).
    var selectedCourse: Course? {
        guard let all = savedCourses, courseIndex < all.count else { return nil }
        return all[courseIndex]
    }

    /// Course select: a course pill clicked.
    func selectCourse(_ i: Int) {
        guard selecting, i >= 0, i <= Self.courses.count else { return }
        courseIndexQuietly(i)
    }

    /// Changes the course from course select without leaving it.
    private func courseIndexQuietly(_ i: Int) {
        selectingCourseChange = true
        courseIndex = i
        selectingCourseChange = false
        previewHole = 0
        showCurrent()
    }

    private func loadSavedCoursesIfNeeded() {
        guard savedCourses == nil, !loadingCourses else { return }
        loadingCourses = true
        let files = Self.courses.map(\.url)
        Task { [weak self] in
            let loaded: [Course] = await Task.detached(priority: .userInitiated) {
                files.compactMap { u in (try? Data(contentsOf: u)).flatMap { try? Course.decoded($0) } }
            }.value
            guard let self else { return }
            self.loadingCourses = false
            self.savedCourses = loaded.count == files.count ? loaded : nil
            if self.selecting || self.menuOpen { self.showCurrent() }
        }
    }

    /// What course select shows, or nil when it isn't up.
    var courseSelect: CourseSelectModel? {
        guard selecting, modeChoice.isRound else { return nil }
        var m = CourseSelectModel.make(course: selectedCourse, names: Self.courses.map(\.name), index: courseIndex,
                                       hole: previewHole, stimpFt: stimpFt, gimmeFt: gimmeFt,
                                       ballPoint: selectMarkers?.ball, cupPoint: selectMarkers?.cup,
                                       loading: loadingCourses || preparing != nil)
        m.players = lineupNames
        return m
    }

    func startRound() {
        guard preparing == nil else { return }
        let stimp = stimpFt
        let gimme = Units.meters(fromFeet: gimmeFt)
        let saved = courseIndex < Self.courses.count ? Self.courses[courseIndex] : nil
        let preloaded = selectedCourse
        fixLineup()
        let players = lineupPlayers
        let playerCount = players.count
        preparing = saved.map { "Loading \($0.name)…" } ?? "Building 18 greens…"
        let seed = UInt64(Date().timeIntervalSince1970 * 1000) & 0xFFFF_FFFF
        lastGreenPutt = nil
        summary = nil
        Task { [weak self] in
            let built: (RoundGroup, [Double])? = await Task.detached(priority: .userInitiated) { () -> (RoundGroup, [Double])? in
                var course: Course
                if let preloaded {
                    course = preloaded
                } else if let saved {
                    guard let data = try? Data(contentsOf: saved.url), let c = try? Course.decoded(data) else { return nil }
                    course = c
                } else {
                    course = Course.generated(seed: seed)
                }
                course.stimpFt = stimp
                return (RoundGroup(course: course, players: playerCount, gimmeM: gimme), course.firstPuttDistancesM())
            }.value
            guard let self else { return }
            self.preparing = nil
            guard let (r, distances) = built else {
                self.rejection = "Couldn't load that course."
                return
            }
            self.selecting = false
            self.selectMarkers = nil
            self.holeDistancesM = distances
            self.beginRound(r, players: players)
        }
    }

    private func nextRoundHole() {
        guard let g0 = group, preparing == nil else { return }
        // The scorecard and the finished hole's result banner fade out together as the next
        // green comes in (build 59 left "Double bogey" up over the next hole).
        withAnimation(.easeOut(duration: 0.6)) {
            scorecardOpen = false
            lastGreenHeadline = ""
        }
        statsTab = false
        preparing = "Next green…"
        tvLog("next green: hole \(g0.holeIndex + 2)")
        Task { [weak self] in
            let g = await Task.detached(priority: .userInitiated) { var g = g0; g.nextHole(); return g }.value
            guard let self else { return }
            self.group = g
            if !g0.holeDone { self.saveRoundRecords() }  // picked up: the hole is scored now
            self.preparing = nil
            self.lastGreenPutt = nil
            self.applyPutter()
            self.turnNote = g.playerCount > 1 ? "\(self.roundPlayerName), you're first on hole \(g.holeIndex + 1)" : nil
            self.showCurrent()
        }
    }

    // MARK: Read trainer

    func nextReadPutt() {
        guard preparing == nil, !rolling else { return }
        preparing = "Reading the green…"
        rejection = nil
        let stimp = stimpFt
        let cached = quizCourses
        var rng = quizRng
        quizRng = SplitMix64(seed: rng.next())
        let files = Self.courses.map(\.url)
        let seed = rng.next()
        Task { [weak self] in
            let result: ([Course], ReadQuiz.Putt?) = await Task.detached(priority: .userInitiated) {
                var rng = SplitMix64(seed: seed)
                let courses = cached ?? files.compactMap { u in (try? Data(contentsOf: u)).flatMap { try? Course.decoded($0) } }
                let pool = courses.isEmpty ? [Course.generated(seed: rng.next(), holes: 3)] : courses
                return (courses, ReadQuiz.pick(from: pool, stimpFt: stimp, rng: &rng))
            }.value
            guard let self else { return }
            self.preparing = nil
            if !result.0.isEmpty { self.quizCourses = result.0 }
            guard let p = result.1 else {
                self.rejection = "Couldn't find a putt to read. Press Return to try again."
                return
            }
            self.readPutt = p
            self.readAnswer = nil
            self.lastGreenPutt = nil
            // Start the dial at the straight distance, rounded to the foot: the read is the adjustment.
            self.readFeelM = Units.meters(fromFeet: max(1, Units.feet(fromMeters: p.read.distanceM).rounded()))
            self.readAim = p.cup
            self.showCurrent()
        }
    }

    /// Return with no putt: lock in the dialed read, show the right one and roll it.
    private func revealRead() {
        guard let p = readPutt, readAnswer == nil, let rend = renderer else { return }
        let a = ReadQuiz.Answer(putt: p, feelM: readFeelM,
                                aimM: ReadQuiz.aimOffsetM(ball: p.ball, cup: p.cup, aimPoint: readAim))
        quiz.record(a)
        readAnswer = a
        store.addRead(a, label: p.label)
        let roll = RollSimulator().simulate(on: p.green, from: p.ball, launchSpeedMps: p.read.launchSpeedMps,
                                            directionRad: p.read.directionRad, cup: p.cup)
        rolling = true
        SoundBoard.shared.roll(roll)
        rend.play(roll) { [weak self] in self?.rolling = false }
    }

    /// A putt in the read trainer: plays his stroke on his read's aim; splits read and stroke error.
    private func readPutted(_ m: ShotMeasurement, _ rend: GreenRenderer) {
        guard let p = readPutt else { return }
        if readAnswer != nil {
            rejection = "Press Return for the next read."
            return
        }
        let aimDir = atan2(readAim.y - p.ball.y, readAim.x - p.ball.x)
        let roll = RollSimulator().simulate(on: p.green, from: p.ball, launchSpeedMps: m.rollOutSpeedMps,
                                            directionRad: aimDir + m.directionRad, cup: p.cup)
        let strokeFeel = m.rollOutSpeedMps * m.rollOutSpeedMps / (2 * p.green.rollingResistanceOnGreenMps2)
        let a = ReadQuiz.Answer(putt: p, feelM: readFeelM, aimM: ReadQuiz.aimOffsetM(ball: p.ball, cup: p.cup, aimPoint: readAim),
                                strokeFeelM: strokeFeel, holed: roll.outcome == .holed)
        quiz.record(a)
        readAnswer = a
        store.addRead(a, label: p.label)
        rolling = true
        SoundBoard.shared.strike(speedMps: m.speedMps)
        SoundBoard.shared.roll(roll)
        rend.play(roll) { [weak self] in self?.rolling = false }
    }

    // MARK: Scene

    func showCurrent() {
        resetPending = false
        guard let rend = renderer else { holeTargetM = drill.currentTargetM; return }
        pinPoint = nil
        if menuOpen || profileOpen {
            // Behind the menu and the stats screen: the first hole of the first course from the air.
            rend.zoneRadiusM = nil
            resetGameDecor(rend)
            if let c = savedCourses?.first, let h = c.holes.first {
                let g = c.green(for: h)
                rend.load(green: g, id: "course-\(c.name)-\(c.seed)-0")
                rend.showOverview(ball: h.start, cup: g.cups[h.cupIndex])
            } else {
                rend.load(green: Self.practiceGreen, id: "practice")
                rend.showOverview(ball: .zero, cup: Vec2(Units.meters(fromFeet: 20), 0))
            }
            return
        }
        if gameSetupOpen || game != nil {
            showGame(rend)
            return
        }
        resetGameDecor(rend)
        if modeChoice.isRound, selecting {
            rend.zoneRadiusM = nil
            guard let c = selectedCourse, previewHole < c.holes.count else {
                // Loading, or a new random course (built when the round starts): the practice green from the air.
                rend.load(green: Self.practiceGreen, id: "practice")
                rend.showOverview(ball: .zero, cup: Vec2(Units.meters(fromFeet: 20), 0))
                selectMarkers = nil
                return
            }
            var course = c
            course.stimpFt = stimpFt
            let h = course.holes[previewHole]
            let g = course.green(for: h)
            let cup = g.cups[h.cupIndex]
            // Same id the round uses, so starting on hole 1 doesn't rebuild the green.
            rend.load(green: g, id: "course-\(course.name)-\(course.seed)-\(previewHole)")
            rend.showOverview(ball: h.start, cup: cup)
            let aspect = viewAspect
            if let b = rend.screenPoint(of: h.start, aspect: aspect), let cp = rend.screenPoint(of: cup, aspect: aspect) {
                selectMarkers = (b, cp)
            } else {
                selectMarkers = nil
            }
            return
        }
        if modeChoice == .read {
            guard let p = readPutt else { return }
            rend.zoneRadiusM = nil
            rend.load(green: p.green, id: "read-\(p.label)-\(p.green.stimpFt)")
            rend.place(ball: p.ball, cup: p.cup, aim: readAim)
            return
        }
        if modeChoice.isRound {
            guard let r = round else { return }
            rend.zoneRadiusM = r.gimmeM > 0 ? r.gimmeM : nil
            rend.load(green: r.green, id: "course-\(r.course.name)-\(r.course.seed)-\(r.holeIndex)")
            // The others' balls where they lie (group rounds).
            rend.setMarkings((group?.otherBalls ?? []).map { .ball(center: $0.at) })
            rend.place(ball: r.ball, cup: r.cup, aim: r.aimPoint)
            updateAimMarker()
            let map = SlopeMap.make(green: r.green, ball: r.ball, cup: r.cup)
            slopeMap = map
            slopeImage = SlopeMapImage.make(map)
        } else {
            holeTargetM = drill.currentTargetM
            rend.load(green: Self.practiceGreen, id: "practice")
            let cup = Vec2(drill.currentTargetM, 0)
            rend.zoneRadiusM = drill.climbRung != nil ? DistanceDrill.climbZoneM(forDistanceM: drill.currentTargetM) : nil
            rend.place(ball: .zero, cup: cup, aim: cup)
        }
    }

    /// The distance card rides the top of the aim pole: it moves with the aim (GSPro style).
    func updateAimMarker() {
        if let g = game, let rend = renderer {
            // Games: the card shows the distance to the aim (and on the dartboard, what it's on).
            pinPoint = g.picking || g.isOver ? nil : rend.screenPoint(of: g.aim, heightM: SceneKitGreen.aimPoleM, aspect: viewAspect)
            return
        }
        guard modeChoice.isRound, let r = round, let rend = renderer else { pinPoint = nil; return }
        pinPoint = rend.screenPoint(of: r.holeDone ? r.cup : r.aimPoint, heightM: SceneKitGreen.aimPoleM, aspect: viewAspect)
    }

    var viewAspect: Double {
        let size = renderer?.view.bounds.size ?? .zero
        return size.height > 0 ? Double(size.width / size.height) : 16.0 / 9.0
    }

    // MARK: Keeping the round moving, and a log to debug it (build 80)

    /// Once a second while the TV is up: a finished hole moves on once a ball is ready, even if
    /// the moment the ball was found was missed (owner, build 79: Sundown hole 2 sat on "Put a
    /// ball down for the next hole" with a ball down).
    private func tick() {
        guard isOpen, resetPending, !rolling, preparing == nil, trackerState == .ready, quitConfirm == nil,
              playerEdit == nil, !menuOpen, !profileOpen, !selecting, game == nil, modeChoice.isRound,
              let g = group, g.currentRound.holeDone, !g.isFinished else { return }
        tvLog("tick: hole \(g.holeIndex + 1) done for \(roundPlayerName) and a ball is ready: next putt")
        nextPuttIfPending()
    }

    /// What the TV did and why, appended to Shots/tv-log.txt (send it back with the shot bundles).
    func tvLog(_ line: String) {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let text = f.string(from: Date()) + " " + line + "\n"
        let dir = PuttTestSession.shotsFolder
        let url = dir.appendingPathComponent("tv-log.txt")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(text.utf8))
            try? h.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }

    // MARK: Quit (owner, build 79): leave a round or game without finishing; nothing is saved

    var canQuitRound: Bool { round.map { !$0.isFinished } ?? false }
    var canQuitGame: Bool { game.map { !$0.isOver } ?? false }

    /// Q, the toolbar's QUIT, or Q on the menu's Play / Games card: asks first.
    func askQuit() {
        guard !rolling, preparing == nil else { return }
        if menuOpen {
            if menuIndex == MenuItem.play.rawValue, canQuitRound { quitConfirm = .round }
            if menuIndex == MenuItem.games.rawValue, canQuitGame { quitConfirm = .game }
            return
        }
        if game != nil, !gameSetupOpen, canQuitGame { quitConfirm = .game; return }
        if modeChoice.isRound, canQuitRound, !selecting { quitConfirm = .round }
    }

    func cancelQuit() { quitConfirm = nil }

    func confirmQuit() {
        guard let q = quitConfirm else { return }
        quitConfirm = nil
        switch q {
        case .round: quitRound()
        case .game: quitGame()
        }
    }

    /// The round goes as if never played: its round file and its putts are deleted.
    func quitRound() {
        guard round != nil, !rolling else { return }
        for seat in roundSeats where seat.player.id != GameSetup.guestID {
            PlayerStore.deleteRound(id: seat.recordID, player: seat.player.id)
            profileData[seat.player.id] = nil
            if let st = seat.store {
                st.removeRecords(from: seat.puttsFrom)
                if let e = st.lastError { saveNote = e }
            }
        }
        group = nil
        roundSeats = []
        turnNote = nil
        summary = nil
        scorecardOpen = false
        statsTab = false
        numbersOpen = false
        lastGreenPutt = nil
        lastGreenHeadline = ""
        mulliganSnapshot = nil
        resetPending = false
        rejection = nil
        openMenu()
    }

    /// The game goes as if never played: its putts and its result are deleted for every player.
    func quitGame() {
        guard let g = game, !rolling else { return }
        for st in g.stores.values { st.deleteFiles() }
        for p in g.players where p.id != GameSetup.guestID {
            PlayerStore.deleteGame(id: g.id, player: p.id)
            profileData[p.id] = nil
        }
        game = nil
        gameSetupOpen = false
        mulliganSnapshot = nil
        resetPending = false
        rejection = nil
        openMenu()
    }

    // MARK: Main menu, scorecard, numbers (owner's references)

    enum MenuItem: Int, CaseIterable, Identifiable {
        case play, practice, games, read, stats, setup
        var id: Int { rawValue }
    }

    func openMenu() {
        guard !rolling else { return }
        menuOpen = true
        profileOpen = false
        gameSetupOpen = false
        scorecardOpen = false
        numbersOpen = false
        matCheckedAt = setupStatus?() ?? matCheckedAt
        loadSavedCoursesIfNeeded()
        showCurrent()
    }

    func pickMenu(_ i: Int) {
        guard let item = MenuItem(rawValue: i), preparing == nil else { return }
        menuIndex = i
        if item == .setup {
            if let go = onSetup { go() } else { rejection = "Launch the app from the Mac window first: Setup needs its camera." }
            return
        }
        menuOpen = false
        // Picking another mode leaves a game in progress (saved as it stands).
        if item == .play || item == .practice || item == .read { endGame() }
        switch item {
        case .games:
            openGames()
        case .stats:
            openProfiles()
        case .play:
            if modeChoice != .round { modeChoice = .round } else if group == nil || group?.isFinished == true { enterCourseSelect() } else { showCurrent() }
        case .practice:
            if modeChoice.isGreen { modeChoice = .fixed } else { showCurrent() }
        case .read:
            if modeChoice != .read { modeChoice = .read } else if readPutt == nil { nextReadPutt() } else { showCurrent() }
        case .setup:
            break
        }
    }

    /// S / Page Up / the toolbar: the scorecard, then its Statistics tab.
    func scorecardKey() {
        if profileOpen { profilePutting.toggle(); return }
        if game != nil || gameSetupOpen { return }
        guard modeChoice.isRound, round != nil, !menuOpen else { return }
        if !scorecardOpen { scorecardOpen = true; statsTab = false } else { statsTab.toggle() }
    }

    /// Play again from the scorecard at the end: back to course select with the same course picked.
    func playAgain() {
        guard !rolling, preparing == nil else { return }
        enterCourseSelect()
    }

    /// The round's card as the TV shows it.
    var scorecardModel: Scorecard? {
        guard let r = round else { return nil }
        return Scorecard(round: r, distancesM: holeDistancesM)
    }

    /// Strokes gained, 3-putts, make % by distance over the holes finished so far.
    var liveSummary: RoundSummary? {
        guard let r = round, !r.scorecard.isEmpty else { return nil }
        return RoundSummary(round: r)
    }

    /// Every putt of this round, or of this drill session, oldest first.
    var shotHistory: [ShotNumbers] {
        if modeChoice.isRound { return round?.putts.map(ShotNumbers.init(green:)) ?? [] }
        if modeChoice == .read { return [] }
        return drill.putts.map(ShotNumbers.init(drill:))
    }

    /// Replays the last roll on the green at half speed, then puts things back.
    func replayLast() {
        guard !rolling, preparing == nil, let rend = renderer else { return }
        var roll: RollResult
        if modeChoice.isRound, let p = round?.putts.last {
            roll = p.roll
            rend.place(ball: p.from, cup: p.cup, aim: p.cup)
        } else if !modeChoice.isGreen, let p = drill.putts.last {
            roll = p.roll
            rend.place(ball: .zero, cup: Vec2(p.targetM, 0), aim: Vec2(p.targetM, 0))
        } else { return }
        roll.samples = roll.samples.map { var s = $0; s.timeSec *= 2; return s }
        roll.durationSec *= 2
        numbersOpen = false
        rolling = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)  // let the camera settle behind the ball
            guard let self, let rend = self.renderer else { return }
            SoundBoard.shared.roll(roll)
            rend.play(roll) { [weak self] in
                guard let self else { return }
                self.rolling = false
                self.showCurrent()
            }
        }
    }

    /// Flat practice green for the drill: ball at the origin, holes out to 60 ft along +x.
    static let practiceGreen: Green = {
        let lo = Vec2(-3, -4.5), hi = Vec2(21, 4.5), rc = 3.0
        var outline: [Vec2] = []
        let corners = [(Vec2(hi.x - rc, hi.y - rc), 0.0), (Vec2(lo.x + rc, hi.y - rc), Double.pi / 2),
                       (Vec2(lo.x + rc, lo.y + rc), Double.pi), (Vec2(hi.x - rc, lo.y + rc), 1.5 * Double.pi)]
        for (c, a0) in corners {
            for k in 0...8 { outline.append(c + Vec2.unit(angleRad: a0 + Double(k) / 8 * Double.pi / 2) * rc) }
        }
        let m = GreenGenerator.marginM
        let grid = HeightGrid(min: lo - Vec2(m, m), max: hi + Vec2(m, m), cellSizeM: 0.5) { _ in 0 }
        return Green(name: "Practice green", seed: 7, stimpFt: 10, outline: outline, heights: grid, cups: [])
    }()

    // MARK: Text

    var modeName: String {
        switch modeChoice {
        case .fixed: return "fixed"
        case .climb: return "climb"
        case .ladder: return "ladder"
        case .random: return "random"
        case .round: return "round"
        case .read: return "read"
        }
    }

    var targetText: String {
        if modeChoice == .read { return readPutt.map { Self.distanceText($0.read.distanceM) } ?? "—" }
        if modeChoice.isRound, let r = round {
            // After the last putt the ball is in the cup: show the score, not "0 in".
            if r.isFinished {
                let tp: Int = r.toPar
                if tp == 0 { return "E" }
                return tp > 0 ? "+\(tp)" : "\(tp)"
            }
            if r.holeDone { return "Done" }
            return Self.distanceText(r.distanceToCupM)
        }
        return "\(Int(Units.feet(fromMeters: holeTargetM).rounded())) ft"
    }

    var statusText: String {
        if let p = preparing { return p }
        if rolling { return "Rolling…" }
        if modeChoice == .read, readAnswer != nil { return "Return = next read" }
        if modeChoice.isRound, let g = group {
            if g.holeDone {
                return g.isFinished ? "Round over · Return = new course" : "Put a ball down for the next hole"
            }
            if resetPending, let n = g.nextUp, n != g.current { return "Put a ball down for \(seatName(n))" }
        }
        switch trackerState {
        case nil, .learning?: return "Learning the mat…"
        case .searching?: return "Place a ball"
        case .ready?: return "Ready"
        case .tracking?: return "Tracking…"
        }
    }

    var statusColor: Color {
        if preparing != nil || rolling { return .yellow }
        switch trackerState {
        case .ready?: return .green
        case .tracking?: return .yellow
        default: return .white
        }
    }

    /// The strip across the top of the TV's hole card.
    var headerText: String {
        if modeChoice == .read { return readAnswer == nil ? "READ THE PUTT" : "THE READ" }
        if modeChoice.isRound {
            guard let r = round else { return "18 HOLES" }
            let stroke = r.strokes.last.map { $0 + (r.holeDone ? 0 : 1) } ?? 1
            return "HOLE \(r.holeIndex + 1)  ·  PAR \(r.hole.par)  ·  STROKE \(stroke)"
        }
        switch modeChoice {
        case .climb: return "CLIMB THE LADDER"
        case .ladder: return "LADDER"
        case .random: return "RANDOM DISTANCE"
        default: return "DISTANCE DRILL"
        }
    }

    /// Lines under the big distance: what the golfer needs to read the putt.
    var infoLines: [String] {
        if modeChoice == .read {
            guard let p = readPutt else { return [] }
            let riseIn = Units.inches(fromMeters: abs(p.read.riseM))
            let dirWord: String = p.read.riseM > 0 ? "uphill" : "downhill"
            let riseText: String = riseIn < 0.5 ? "Level" : String(format: "%.0f in %@", riseIn, dirWord)
            var l: [String] = [riseText + String(format: " · stimp %g", p.green.stimpFt)]
            let aim = ReadQuiz.aimOffsetM(ball: p.ball, cup: p.cup, aimPoint: readAim)
            let yours: String = "Your read: plays like " + Self.distanceText(readFeelM)
            l.append(yours + " · " + Self.aimText(aim))
            if readAnswer == nil { l.append("↑↓ feel · ←→ or click aim · Return to check, or putt it") }
            return l
        }
        if modeChoice.isRound {
            guard let r = round else { return [] }
            if r.isFinished {
                let total: Int = r.scorecard.reduce(0) { $0 + $1.strokes }
                return ["\(r.course.name) · \(total) putts"]
            }
            if r.holeDone { return [] }
            var l: [String] = []
            let rise = r.riseToCupM
            let riseIn = Units.inches(fromMeters: abs(rise))
            l.append(riseIn < 0.5 ? "Level" : String(format: "%.0f in %@", riseIn, rise > 0 ? "uphill" : "downhill"))
            if gridVisible {
                let plays = FeelDistance.playsLikeM(pathM: r.distanceToCupM, riseM: rise, stimpFt: r.green.stimpFt)
                l.append("Plays like " + Self.distanceText(plays))
            }
            let off = r.aimOffsetM
            if abs(off) > 0.005 {
                let cups = abs(off) / Cup.radiusM / 2
                l.append(String(format: "Aim %g cup%@ %@", (cups * 2).rounded() / 2, cups > 0.75 ? "s" : "", off > 0 ? "left" : "right"))
            }
            return l
        }
        var l = [String(format: "to the hole · stimp %g", stimpFt)]
        if let c = drill.climbRung {
            l.append("Rung \(c.index + 1) of \(c.count) · stop within " + Self.lengthText(DistanceDrill.climbZoneM(forDistanceM: holeTargetM)))
        }
        return l
    }

    /// Top right: session numbers.
    var statsLines: [String] {
        if modeChoice == .read {
            guard !quiz.answers.isEmpty else { return [] }
            var l = ["\(quiz.answers.count) read\(quiz.answers.count == 1 ? "" : "s")"]
            if let f = quiz.meanAbsFeelErrorM { l.append("Feel off by " + Self.lengthText(f) + " avg") }
            if let b = quiz.meanFeelErrorM, quiz.answers.count >= 3, abs(b) >= Units.meters(fromFeet: 0.5) {
                let way: String = b > 0 ? " long" : " short"
                l.append("You read putts " + Self.lengthText(b) + way)
            }
            if let a = quiz.meanAbsAimErrorM { l.append("Aim off by " + Self.lengthText(a) + " avg") }
            if let s = quiz.meanAbsStrokeErrorM { l.append("Stroke off by " + Self.lengthText(s) + " avg") }
            return l
        }
        if modeChoice.isRound {
            guard let r = round else { return [] }
            let card = r.scorecard
            guard !card.isEmpty else { return [] }
            let tp = r.toPar
            let s = RoundSummary(round: r)
            return ["\(r.course.name) · \(tp == 0 ? "E" : (tp > 0 ? "+\(tp)" : "\(tp)")) thru \(card.count)",
                    "\(s.strokes) putts · \(s.threePutts) three-putt\(s.threePutts == 1 ? "" : "s")",
                    String(format: "Strokes gained %+.1f", s.strokesGained)]
        }
        var l: [String] = []
        if drill.climbRung != nil {
            l.append("This climb: \(drill.climbPutts) putt\(drill.climbPutts == 1 ? "" : "s")")
            if let b = climbBest { l.append("Best climb: \(b) putts") }
        }
        guard let s = stats else { return l }
        l += ["\(s.count) putt\(s.count == 1 ? "" : "s") · \(s.holed) holed",
              "Avg leave " + Self.lengthText(s.averageLeaveM),
              String(format: "Inside 3 ft %.0f%%", s.insideThreeFeet * 100)]
        if s.count >= 2 {
            l.append("Avg " + Self.lengthText(s.meanLongM) + (s.meanLongM >= 0 ? " long" : " short")
                     + " · spread ±" + Self.lengthText(s.longSpreadM))
            l.append(String(format: "Start line spread ±%.1f°", Units.degrees(fromRadians: s.startLineSpreadRad)))
        }
        return l
    }

    /// "Aim at the hole", "Aim 4 in left (1 cup)".
    static func aimText(_ offsetM: Double) -> String {
        let inches = Units.inches(fromMeters: abs(offsetM))
        if inches < 0.5 { return "aim at the hole" }
        let cups = abs(offsetM) / (2 * Cup.radiusM)
        let c: Double = (cups * 2).rounded() / 2
        let side: String = offsetM > 0 ? " left" : " right"
        var text: String = "aim " + lengthText(offsetM) + side
        if c >= 0.5 {
            let plural: String = c > 1 ? "s" : ""
            text += String(format: " (%g cup%@)", c, plural)
        }
        return text
    }

    /// "7 in", "2 ft 3 in", rounded to the inch.
    static func lengthText(_ m: Double) -> String {
        let inches = Int(Units.inches(fromMeters: abs(m)).rounded())
        if inches < 12 { return "\(inches) in" }
        return inches % 12 == 0 ? "\(inches / 12) ft" : "\(inches / 12) ft \(inches % 12) in"
    }

    /// Feet for longer putts, feet and inches inside 10 ft.
    static func distanceText(_ m: Double) -> String {
        let ft = Units.feet(fromMeters: m)
        return ft >= 10 ? "\(Int(ft.rounded())) ft" : lengthText(m)
    }

    static func resultText(_ p: DrillPutt) -> String {
        if p.holed { return "Holed!" }
        let along = Units.inches(fromMeters: p.longM)
        let side = Units.inches(fromMeters: p.leftM)
        var parts: [String] = []
        if abs(along) >= 0.5 { parts.append(lengthText(p.longM) + (along > 0 ? " long" : " short")) }
        if abs(side) >= 0.5 { parts.append(lengthText(p.leftM) + (side > 0 ? " left" : " right")) }
        return parts.isEmpty ? "Lip!" : parts.joined(separator: ", ")
    }

    static func resultColor(_ p: DrillPutt) -> Color {
        if p.holed { return .green }
        return p.leaveM <= Units.meters(fromFeet: 3) ? Color(red: 0.6, green: 1, blue: 0.6) : .orange
    }

    var climbText: String? {
        guard drill.climbRung != nil, let p = lastPutt else { return nil }
        if let s = climbCleared { return "Ladder cleared in \(s) putts!" + (climbBest == s ? " Best yet." : "") }
        return DistanceDrill.inClimbZone(p) ? "In the zone: up a rung" : "Outside the zone: go again"
    }

    /// The round's result card headline.
    private func greenResultText(_ p: GreenPutt) -> String {
        guard let r = round else { return "" }
        if p.holed, let s = r.strokes.last {
            let d = s - r.hole.par
            return d <= 0 ? "Holed! " + Self.scoreName(d) : "Holed · " + Self.scoreName(d)
        }
        // Inside the gimme circle: the score with the gimme counted, e.g. "Bogey (gimme)".
        if p.gimme, let s = r.strokes.last { return Self.scoreName(s - r.hole.par) + " (gimme)" }
        if r.holeDone { return "Picked up" }
        let toCup = p.cup - p.from
        let rest = p.roll.finalPosition - p.cup
        let u = toCup.normalized, n = Vec2(-u.y, u.x)
        let along = rest.dot(u), side = rest.dot(n)
        var parts: [String] = []
        if abs(Units.inches(fromMeters: along)) >= 0.5 { parts.append(Self.lengthText(along) + (along > 0 ? " long" : " short")) }
        if abs(Units.inches(fromMeters: side)) >= 0.5 { parts.append(Self.lengthText(side) + (side > 0 ? " left" : " right")) }
        var t = parts.isEmpty ? "Lip!" : parts.joined(separator: ", ")
        if p.outOfBounds { t += " · in the rough, +1, replay" }
        return t
    }

    /// "Par", "Bogey", "Birdie"… for strokes relative to par.
    static func scoreName(_ toPar: Int) -> String {
        switch toPar {
        case ..<(-2): return "\(-toPar) under par"
        case -2: return "Eagle"
        case -1: return "Birdie"
        case 0: return "Par"
        case 1: return "Bogey"
        case 2: return "Double bogey"
        case 3: return "Triple bogey"
        default: return "+\(toPar)"
        }
    }

    static func greenResultColor(_ p: GreenPutt) -> Color {
        if p.holed { return .green }
        if p.gimme { return Color(red: 0.6, green: 1, blue: 0.6) }
        if p.outOfBounds { return Color(red: 1, green: 0.45, blue: 0.4) }
        return p.leaveM <= Units.meters(fromFeet: 3) ? Color(red: 0.6, green: 1, blue: 0.6) : .orange
    }

    static func startLineText(_ rad: Double) -> String {
        let deg = Units.degrees(fromRadians: rad)
        if abs(deg) < 0.05 { return "0.0°" }
        return String(format: "%.1f° %@", abs(deg), deg > 0 ? "L" : "R")
    }
}

/// Target-action shim for the TV's click recognizer.
final class ClickTarget: NSObject {
    private let action: (CGPoint) -> Void
    init(_ action: @escaping (CGPoint) -> Void) { self.action = action }
    @objc func fire(_ g: NSClickGestureRecognizer) { action(g.location(in: g.view)) }
}

/// Borderless full-screen window on the TV that can still take keys.
final class TVWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
