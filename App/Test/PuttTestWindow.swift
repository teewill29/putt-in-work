import AppKit
import AVFoundation
import PuttCore
import SwiftUI

/// One putt as shown in the list.
struct ShotRow: Identifiable {
    let id: Int
    let time: Date
    let report: ShotReport
    let savedAs: String?
    var bundle: ShotBundle?
    var file: URL?
    /// Where the ball really stopped (address center to rest center), typed in by the golfer.
    var measuredRestM: Double?
}

/// The test screen (SPEC.md "Test screen"): live camera with the tracker's view drawn on top,
/// each putt's speed and start direction in big type, real frame rate and drops, and a shot
/// bundle saved for every putt.
@MainActor
final class PuttTestSession: ObservableObject {
    @Published private(set) var preview: CGImage?
    @Published private(set) var imageSize = CGSize(width: 1920, height: 1080)
    @Published private(set) var snapshot: PuttTestEngine.Snapshot?
    @Published private(set) var shots: [ShotRow] = []
    @Published private(set) var timingLine = "Waiting for frames…"
    @Published private(set) var cameraLine = ""
    @Published private(set) var problem: String?
    @Published private(set) var stimpFt: Double = PuttTestSession.savedStimpFt
    /// Tape reading for the last putt: start mark to the back of the stopped ball.
    @Published var restText = ""
    @Published private(set) var restMessage = ""
    /// The mat's real speed from the putts measured this session.
    @Published private(set) var speedFit: MatSpeedFit?
    @Published private(set) var roi: PixelBox?
    @Published private(set) var ballRadiusPx = 20.0
    @Published private(set) var markers: [Vec2] = []
    @Published private(set) var zoneOutline: [Vec2] = []

    let source: LiveFrameSource
    private let cameraID: String
    private let cameraName: String
    private var engine: PuttTestEngine?
    private var lens: LensIntrinsics?
    private var mat: MatCalibration?
    private var nextShot = 1
    private let sessionFolder: URL
    /// The TV's play controller listens here: every putt's report, and the tracker's state when it changes.
    var onShot: ((ShotReport) -> Void)?
    var onState: ((BallTracker.State) -> Void)?

    /// For the TV's Setup card.
    var setupCameraID: String { cameraID }
    /// When this camera's mat marks were last set or checked.
    var matCheckedAt: Date? {
        let saved = CalibrationStore.allMats(cameraID: cameraID).map(\.checkedAt).max()
        return [mat?.checkedAt, saved].compactMap { $0 }.max()
    }

    init?(cameraID: String) {
        guard let device = AVCaptureDevice(uniqueID: cameraID) else { return nil }
        self.cameraID = cameraID
        cameraName = device.localizedName
        source = LiveFrameSource(device: device)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm"
        sessionFolder = Self.shotsFolder.appendingPathComponent(f.string(from: Date()), isDirectory: true)
    }

    static var shotsFolder: URL { CalibrationStore.directory.appendingPathComponent("Shots", isDirectory: true) }

    func start() {
        // Open the camera first: the saved lens and mat depend on the mode it runs in.
        source.discardsLateFrames = false
        do {
            try source.start()
        } catch {
            problem = error.localizedDescription
            return
        }
        guard let mode = source.mode else { problem = "The camera didn't report its mode."; return }
        cameraLine = "\(cameraName), \(mode.description)"
        // The phone's autofocus hunting blurs the ball and moves its center a few pixels, which
        // kept the tracker from ever calling it still. Let focus settle on the mat, then lock it.
        let src = source, line = cameraLine
        src.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            let locked = src.lockFocus()
            Task { @MainActor in self?.cameraLine = line + (locked ? " · focus locked" : " · focus can't be locked") }
        }
        guard let cal = CalibrationStore.load(cameraID: cameraID, width: mode.width, height: mode.height), cal.isUsable else {
            problem = "No usable lens calibration for this camera at \(mode.width)×\(mode.height). Do the lens calibration first."
            source.stop()
            return
        }
        guard let mat = CalibrationStore.loadMat(cameraID: cameraID, width: mode.width, height: mode.height) else {
            problem = "No mat set up for this camera at \(mode.width)×\(mode.height). Do Mat setup first."
            source.stop()
            return
        }
        guard let tracker = BallTracker(mat: mat, lens: cal.intrinsics) else {
            problem = "The tracking zone is outside the picture. Set the mat up again."
            source.stop()
            return
        }
        lens = cal.intrinsics
        self.mat = mat
        roi = tracker.roi
        zoneOutline = tracker.zoneOutlinePx
        ballRadiusPx = tracker.ballRadiusPx
        markers = mat.crossesPx
        let engine = PuttTestEngine(tracker: tracker)
        engine.setProfile(launchProfile)
        engine.onPreview = { [weak self] cg, w, h in
            Task { @MainActor in self?.showPreview(cg, w, h) }
        }
        engine.onUpdate = { [weak self] events, snap in
            Task { @MainActor in self?.update(events, snap) }
        }
        engine.onTiming = { [weak self] t in
            Task { @MainActor in self?.showTiming(t) }
        }
        source.onFrame = { engine.frameArrived($0) }
        source.onDrop = { engine.frameDropped() }
        self.engine = engine
        if Date().timeIntervalSince(mat.checkedAt) > 12 * 3600 {
            problem = "Tip: run Check mat at the start of each session (last checked \(mat.checkedAt.formatted(date: .abbreviated, time: .shortened)))."
        }
    }

    func stop() {
        source.onFrame = nil
        source.onDrop = nil
        source.stop()
    }

    func relearn() { engine?.requestReset() }

    /// The putter in play (build 82): named in every shot bundle, and its launch profile used by
    /// the fit for what the camera can't see.
    private(set) var putterName: String?
    private(set) var launchProfile = LaunchProfile.standard

    func setPutter(name: String, profile: LaunchProfile) {
        putterName = name
        launchProfile = profile
        engine?.setProfile(profile)
    }

    func changeStimp(by d: Double) { setStimp(stimpFt + d) }

    static var savedStimpFt: Double {
        let v = UserDefaults.standard.double(forKey: "mat.stimpFt")
        return v > 0 ? v : 10
    }

    private func setStimp(_ v: Double) {
        stimpFt = min(30, max(4, v))
        UserDefaults.standard.set(stimpFt, forKey: "mat.stimpFt")
    }

    /// The putt the tape reading goes with: the newest one that has a measurement.
    var measurableShotID: Int? { shots.first(where: { $0.report.measurement != nil })?.id }

    /// Stores the typed tape reading on the last measured putt, re-saves its bundle and refits the mat speed.
    func enterRest() {
        guard let id = measurableShotID, let i = shots.firstIndex(where: { $0.id == id }) else {
            restMessage = "No measured putt to go with it yet."
            return
        }
        guard let back = MeasuredLength.meters(from: restText) else {
            restMessage = "\"\(restText)\" isn't a length I can read. Type inches, like 47 1/4."
            return
        }
        let rest = MeasuredRoll.restDistanceM(toBackOfBallM: back)
        shots[i].measuredRestM = rest
        if var b = shots[i].bundle, let url = shots[i].file {
            b.measuredRestDistanceM = rest
            shots[i].bundle = b
            do { try b.jsonData().write(to: url, options: .atomic) } catch {
                problem = "Couldn't save the tape reading: \(error.localizedDescription)"
            }
        }
        restText = ""
        restMessage = "Putt #\(id): stopped \(MeasuredLength.feetInchesText(meters: rest)) from the start (ball center)."
        refitSpeed()
    }

    func clearRest(id: Int) {
        guard let i = shots.firstIndex(where: { $0.id == id }) else { return }
        shots[i].measuredRestM = nil
        if var b = shots[i].bundle, let url = shots[i].file {
            b.measuredRestDistanceM = nil
            shots[i].bundle = b
            try? b.jsonData().write(to: url, options: .atomic)
        }
        refitSpeed()
    }

    private func refitSpeed() {
        let samples = shots.compactMap { row -> MeasuredRoll? in
            guard let m = row.report.measurement, let r = row.measuredRestM else { return nil }
            return MeasuredRoll(speedMps: m.rollOutSpeedMps, restDistanceM: r)
        }
        speedFit = MatSpeedFit.fit(samples)
    }

    func useFittedSpeed() {
        guard let f = speedFit else { return }
        setStimp(f.stimpFt)
    }

    /// Where the roll model puts the ball for this launch speed: the fitted mat speed if there is one.
    func predictedRestM(_ mps: Double) -> Double {
        (speedFit?.roll ?? FlatRoll(stimpFt: stimpFt)).stopDistanceM(launchSpeedMps: mps)
    }

    var speedFitText: String? {
        guard let f = speedFit else { return nil }
        let check = f.count >= 3
            ? String(format: "finishes predicted within ±%.1f%% (RMS)", f.rmsRelativeError * 100)
            : "measure at least 3 putts to check it"
        return String(format: "Your mat: stimp %.1f from %d measured putts · ", f.stimpFt, f.count) + check
    }

    private func showPreview(_ cg: CGImage, _ w: Int, _ h: Int) {
        preview = cg
        imageSize = CGSize(width: w, height: h)
    }

    private func showTiming(_ t: PuttTestEngine.Timing) {
        timingLine = String(format: "%.1f fps delivered (median %.1f) · %d dropped by macOS · %d gaps · %d skipped by tracker · %d frames",
                            t.deliveredFps, t.medianFps, t.dropped, t.gaps, t.skippedByTracker, t.frames)
    }

    private func update(_ events: [BallTracker.Event], _ snap: PuttTestEngine.Snapshot) {
        let changed = snapshot?.state != snap.state
        snapshot = snap
        for e in events {
            if case .shot(let report) = e { record(report) }
        }
        if changed { onState?(snap.state) }
    }

    /// The mat's own speed: this session's tape fit, else the speed last chosen for the roll-out.
    var matStimpFt: Double? {
        speedFit?.stimpFt ?? (UserDefaults.standard.object(forKey: "mat.stimpFt") != nil ? stimpFt : nil)
    }

    private func record(_ report: ShotReport) {
        var saved: String?
        var savedBundle: ShotBundle?
        var savedURL: URL?
        if let lens, let mat, let engine {
            let t = engine.latestTiming
            var bundle = ShotBundle(createdAt: Date(), appBuild: BuildInfo.summary, cameraName: cameraName,
                                    cameraMode: source.mode?.description ?? "?", deliveredFps: t?.deliveredFps,
                                    droppedFrames: t?.dropped, lens: lens, mat: mat, roi: engine.tracker.roi,
                                    ballRadiusPx: engine.tracker.ballRadiusPx, report: report)
            bundle.putterName = putterName
            bundle.launchProfile = launchProfile
            do {
                try FileManager.default.createDirectory(at: sessionFolder, withIntermediateDirectories: true)
                let name = String(format: "shot-%03d.json", nextShot)
                let url = sessionFolder.appendingPathComponent(name)
                try bundle.jsonData().write(to: url, options: .atomic)
                saved = name
                savedBundle = bundle
                savedURL = url
            } catch {
                problem = "Couldn't save the shot: \(error.localizedDescription)"
            }
        }
        shots.insert(ShotRow(id: nextShot, time: Date(), report: report, savedAs: saved, bundle: savedBundle,
                             file: savedURL), at: 0)
        if report.measurement != nil { restMessage = "" }
        nextShot += 1
        onShot?(report)
    }

    /// The shot the TV just played (the newest row): the one a mulligan flags.
    private var playedShotID: Int?

    func playedOnTV() { playedShotID = shots.first?.id }

    /// Cmd+M: the putt played on the TV was a misread. Its bundle stays on disk, rewritten with
    /// `mulligan: true` so it can be found and diagnosed later.
    func markMulligan() {
        guard let id = playedShotID, let i = shots.firstIndex(where: { $0.id == id }),
              var b = shots[i].bundle, let url = shots[i].file else { return }
        playedShotID = nil
        b.mulligan = true
        do {
            try b.jsonData().write(to: url, options: .atomic)
            shots[i].bundle = b
        } catch {
            problem = "Couldn't mark the shot as a mulligan: \(error.localizedDescription)"
        }
    }

    func openShotsFolder() {
        let url = FileManager.default.fileExists(atPath: sessionFolder.path) ? sessionFolder : Self.shotsFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    // MARK: Text

    static func speedText(_ mps: Double) -> String { String(format: "%.1f mph", mps * 2.236936) }

    static func directionText(_ rad: Double) -> String {
        let deg = Units.degrees(fromRadians: rad)
        if abs(deg) < 0.05 { return "0.0° straight" }
        return String(format: "%.1f° %@", abs(deg), deg > 0 ? "left" : "right")
    }

    func rollText(_ mps: Double) -> String {
        let d = FlatRoll(stimpFt: stimpFt).stopDistanceM(launchSpeedMps: mps)
        return String(format: "rolls %.1f ft on a stimp %.1f green", Units.feet(fromMeters: d), stimpFt)
    }

    var statusText: String {
        switch snapshot?.state {
        case nil, .learning?: return "Learning the mat… keep it clear"
        case .searching?: return "Put a ball on your spot"
        case .ready?: return "Ready: putt"
        case .tracking?: return "Tracking…"
        }
    }

    var statusColor: Color {
        switch snapshot?.state {
        case .ready?: return .green
        case .tracking?: return .yellow
        default: return .secondary
        }
    }
}

@MainActor
final class PuttTestController {
    let session: PuttTestSession
    let play = PlayController()
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var closeObserver: NSObjectProtocol?
    private let onClose: () -> Void
    private var closed = false

    static func start(cameraID: String, onClose: @escaping () -> Void) -> PuttTestController? {
        guard let session = PuttTestSession(cameraID: cameraID) else { return nil }
        let c = PuttTestController(session: session, onClose: onClose)
        c.open()
        return c
    }

    private init(session: PuttTestSession, onClose: @escaping () -> Void) {
        self.session = session
        self.onClose = onClose
    }

    private func open() {
        let screen = Displays.builtIn ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let w = NSWindow(contentRect: visible.insetBy(dx: visible.width * 0.02, dy: visible.height * 0.02),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Putt In Work: live camera and stats"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: PuttTestView(session: session, play: play))
        let play = play
        let shotSession = session
        session.onShot = { [weak shotSession] report in
            play.learnLaunch(report)
            let before = play.puttsPlayed
            play.shot(report)
            if play.puttsPlayed != before { shotSession?.playedOnTV() }
        }
        session.onState = { play.trackerStateChanged($0) }
        play.onPutter = { [weak shotSession] name, profile in shotSession?.setPutter(name: name, profile: profile) }
        play.setupStatus = { [weak self] in self?.session.matCheckedAt }
        play.onSetup = { [weak self] in self?.runSetup() }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w,
                                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.finish() }
        }
        w.makeKeyAndOrderFront(nil)
        window = w
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window || (e.window != nil && e.window === self.play.window) else { return e }
            return self.handle(e) ? nil : e
        }
        session.start()
    }

    /// Setup card on the TV: this camera is needed for Mat setup, so close here (and the TV), and
    /// let the putt test panel open Mat setup, then this again with the TV.
    private func runSetup() {
        let cam = session.setupCameraID
        close()
        NotificationCenter.default.post(name: .puttSetupFromTV, object: cam)
    }

    private func handle(_ e: NSEvent) -> Bool {
        if play.isOpen, play.putterCheck != nil, play.playerEdit == nil {
            // The putter check: typing goes to the tape box; Esc goes back to Stats.
            if e.keyCode == 53 { play.closePutterCheck(); return true }
            if let editor = e.window?.firstResponder as? NSTextView, editor.isFieldEditor { return false }
            if [36, 76].contains(Int(e.keyCode)) { play.commitTape() }
            if [15, 11].contains(Int(e.keyCode)) { session.relearn() }
            return true
        }
        if play.isOpen, play.playerEdit != nil {
            // The TV's player name box: typing goes to it; Esc cancels, Return saves.
            if e.keyCode == 53 { play.cancelPlayerEdit(); return true }
            if let editor = e.window?.firstResponder as? NSTextView, editor.isFieldEditor { return false }
            if [36, 76].contains(Int(e.keyCode)) { play.commitPlayerEdit() }
            return true
        }
        if let editor = e.window?.firstResponder as? NSTextView, editor.isFieldEditor {
            // Typing a tape reading: keys go to the field. Esc leaves it.
            if e.keyCode == 53 { e.window?.makeFirstResponder(nil); return true }
            return false
        }
        if e.keyCode == 46, e.modifierFlags.contains(.command) {
            // Cmd+M: mulligan (a misread). Not the window's minimize.
            guard play.isOpen else { return false }
            if play.mulligan() { session.markMulligan() }
            return true
        }
        if play.isOpen, play.exportPicker != nil {
            // The CSV export box on Stats: ↑/↓ choose, ←/→ date or round, Return save, Esc close.
            switch Int(e.keyCode) {
            case 53, 7: play.closeExport()
            case 36, 76, 121: play.commitExport()
            case 126, 116: play.exportMoveKind(by: -1)
            case 125: play.exportMoveKind(by: 1)
            case 123: play.exportStep(older: false)
            case 124: play.exportStep(older: true)
            default: break
            }
            return true
        }
        if play.isOpen, play.quitConfirm != nil {
            // "Quit this round?": Return / Page Down quits, Esc / Page Up / B keeps playing.
            switch Int(e.keyCode) {
            case 36, 76, 121: play.confirmQuit()
            case 53, 116, 11: play.cancelQuit()
            default: break
            }
            return true
        }
        switch Int(e.keyCode) {
        case 35:  // P: the highlighted player's next putter (Stats screen)
            guard play.isOpen, play.profileOpen else { return false }
            play.cyclePutter(play.profileIndex)
        case 7:  // X: export the highlighted player's putts to CSV (Stats screen)
            guard play.isOpen, play.profileOpen else { return false }
            play.openExport()
        case 8:  // C: putter check for the highlighted player's putter (Stats screen)
            guard play.isOpen, play.profileOpen else { return false }
            play.openPutterCheck(play.profileIndex)
        case 14:  // E: rename the highlighted player (Stats screen)
            guard play.isOpen, play.profileOpen else { return false }
            play.beginRename(play.profileIndex)
        case 12:  // Q: quit the round or game (asks first; nothing from it is saved)
            guard play.isOpen else { return false }
            play.askQuit()
        case 53:  // Esc on the TV: back to its main menu, and from the menu, close it. Else the putt test.
            if e.window === play.window {
                if play.profileOpen { play.closeProfiles() } else if play.gameSetupOpen && !play.menuOpen { play.closeGameSetup() } else if play.numbersOpen { play.numbersOpen = false } else if play.menuOpen { play.closeTV() } else { play.openMenu() }
            } else { close() }
        case 1, 116:  // S, Page Up (clicker): scorecard, then its Statistics tab
            guard play.isOpen else { return false }
            play.scorecardKey()
        case 45:  // N: shot numbers (on the Stats screen: a new player)
            if play.isOpen, play.profileOpen || (play.gameSetupOpen && !play.menuOpen) { play.beginAddPlayer(); return true }
            guard play.isOpen, !play.menuOpen, !play.profileOpen, play.game == nil, !play.gameSetupOpen else { return false }
            play.numbersOpen.toggle()
        case 15, 11:  // R, B (clicker): check for the ball
            session.relearn()
        case 126:  // Up arrow: the drill's hole farther, or the roll-out green faster
            if play.isOpen { play.changeTarget(byFt: 1) } else { session.changeStimp(by: 1) }
        case 125:  // Down arrow
            if play.isOpen { play.changeTarget(byFt: -1) } else { session.changeStimp(by: -1) }
        case 124:  // Right arrow: aim right (round) or green faster (drill)
            guard play.isOpen else { return false }
            play.arrow(left: false)
        case 123:  // Left arrow
            guard play.isOpen else { return false }
            play.arrow(left: true)
        case 0:  // A: aim back at the hole
            guard play.isOpen else { return false }
            play.resetAim()
        case 5:  // G: slope grid on/off
            guard play.isOpen else { return false }
            play.gridVisible.toggle()
        case 46:  // M: sound on/off
            guard play.isOpen else { return false }
            play.soundOn.toggle()
        case 18, 19, 20, 21:  // 1–4 on course select: who's in that seat
            guard play.isOpen, play.selecting, !play.menuOpen else { return false }
            play.cycleSeat([18: 0, 19: 1, 20: 2, 21: 3][Int(e.keyCode)] ?? 0)
        case 36, 76, 121, 49:  // Return, Enter, Page Down, Space: next hole
            guard play.isOpen else { return false }
            play.skip()
        default:
            return false
        }
        return true
    }

    func close() {
        window?.close()
        finish()
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        play.closeTV()
        session.onShot = nil
        session.onState = nil
        session.stop()
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        if let o = closeObserver { NotificationCenter.default.removeObserver(o) }
        closeObserver = nil
        window = nil
        onClose()
    }
}

struct PuttTestView: View {
    @ObservedObject var session: PuttTestSession
    @ObservedObject var play: PlayController
    @FocusState private var restFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.statusText)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundColor(session.statusColor)
                Spacer()
                Button("Check for ball (B)") { session.relearn() }
                    .font(.system(size: 20, weight: .semibold))
                    .controlSize(.large)
                    .help("Looks at the mat again from scratch. Use it when the ball is down but the app doesn't see it. Keep feet and putter off the band for a second.")
                Button("Open shots folder") { session.openShotsFolder() }
            }
            PlayPanel(play: play, matStimpFt: session.matStimpFt)
            if let p = session.problem {
                Text(p).font(.system(size: 17)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let n = session.snapshot?.note {
                Text(n).font(.system(size: 20, weight: .semibold)).foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 16) {
                picture
                    .frame(minWidth: 500, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
                results
                    .frame(width: 430)
            }
            Text(session.timingLine).font(.system(.callout, design: .monospaced))
            Text("Esc = close · B or R = check for ball (relearns the mat; keep the putter off it) · ↑/↓ = green speed for the roll-out · Return saves a tape reading · \(session.cameraLine)")
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(minWidth: 1000, minHeight: 620)
    }

    @ViewBuilder private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last = session.shots.first {
                if let m = last.report.measurement {
                    Text(PuttTestSession.speedText(m.speedMps))
                        .font(.system(size: 72, weight: .heavy, design: .rounded))
                    Text(PuttTestSession.directionText(m.directionRad))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    Text(session.rollText(m.rollOutSpeedMps)).font(.system(size: 22))
                    if let r = last.measuredRestM {
                        Text(restCompare(r, m.rollOutSpeedMps)).font(.system(size: 22)).foregroundColor(.green)
                    }
                    Text(String(format: "%d points over %.2f s · scatter %.1f mm across, %.1f mm along",
                                m.pointCount, m.spanSec, m.lineRmsM * 1000, m.alongRmsM * 1000)
                         + (m.skidSec.flatMap { $0 > 0 ? String(format: " · skid %.2f s", $0) : nil } ?? ""))
                        .font(.callout).foregroundColor(.secondary)
                } else {
                    Text(last.report.rejection ?? "Re-hit")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No putts yet").font(.system(size: 30, weight: .bold)).foregroundColor(.secondary)
            }
            restEntry
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(session.shots) { row in
                        Text(line(row)).font(.system(.body, design: .monospaced))
                            .foregroundColor(row.report.measurement == nil ? .red : .primary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var restEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let id = session.measurableShotID {
                Text("Putt #\(id) stopped on the mat? Tape from the start mark to the back of the ball:")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("inches, e.g. 47 1/4", text: $session.restText)
                        .focused($restFocused)
                        .onSubmit { session.enterRest(); restFocused = false }
                        .frame(width: 170)
                    Button("Save") { session.enterRest(); restFocused = false }
                        .disabled(session.restText.trimmingCharacters(in: .whitespaces).isEmpty)
                    if session.shots.first(where: { $0.id == id })?.measuredRestM != nil {
                        Button("Clear") { session.clearRest(id: id) }
                    }
                }
            }
            if !session.restMessage.isEmpty {
                Text(session.restMessage).font(.callout).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let t = session.speedFitText {
                Text(t).font(.system(size: 17, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if let f = session.speedFit, abs(f.stimpFt - session.stimpFt) >= 0.05 {
                    Button(String(format: "Use stimp %.1f for the roll-out", f.stimpFt)) { session.useFittedSpeed() }
                }
            }
        }
    }

    private func restCompare(_ rest: Double, _ mps: Double) -> String {
        let pred = session.predictedRestM(mps)
        return "stopped \(MeasuredLength.feetInchesText(meters: rest)), model says \(MeasuredLength.feetInchesText(meters: pred))"
    }

    private func line(_ row: ShotRow) -> String {
        let n = String(format: "#%-3d", row.id)
        guard let m = row.report.measurement else { return "\(n) re-hit (\(row.report.points.count) pts)" }
        var s = "\(n) " + PuttTestSession.speedText(m.speedMps).padding(toLength: 9, withPad: " ", startingAt: 0)
            + PuttTestSession.directionText(m.directionRad) + "  (\(m.pointCount) pts)"
        if let r = row.measuredRestM {
            let diffIn = Units.inches(fromMeters: r - session.predictedRestM(m.rollOutSpeedMps))
            s += "  stopped " + MeasuredLength.feetInchesText(meters: r) + String(format: " (%+.1f in vs model)", diffIn)
        }
        return s
    }

    private var picture: some View {
        GeometryReader { geo in
            let iw = max(session.imageSize.width, 1), ih = max(session.imageSize.height, 1)
            let s = min(geo.size.width / iw, geo.size.height / ih)
            ZStack(alignment: .topLeading) {
                if let img = session.preview {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: iw * s, height: ih * s)
                } else {
                    Color.black.frame(width: iw * s, height: ih * s)
                }
                Canvas { ctx, _ in draw(&ctx, scale: s) }
                    .frame(width: iw * s, height: ih * s)
                    .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, scale s: CGFloat) {
        func pt(_ v: Vec2) -> CGPoint { CGPoint(x: v.x * s, y: v.y * s) }
        // The band the tracker looks in: anything outside it is ignored.
        if let first = session.zoneOutline.first {
            var zp = Path()
            zp.move(to: pt(first))
            for q in session.zoneOutline.dropFirst() { zp.addLine(to: pt(q)) }
            zp.closeSubpath()
            ctx.stroke(zp, with: .color(.cyan.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        }
        for m in session.markers {
            let c = pt(m)
            var p = Path()
            p.move(to: CGPoint(x: c.x - 8, y: c.y)); p.addLine(to: CGPoint(x: c.x + 8, y: c.y))
            p.move(to: CGPoint(x: c.x, y: c.y - 8)); p.addLine(to: CGPoint(x: c.x, y: c.y + 8))
            ctx.stroke(p, with: .color(.green.opacity(0.7)), lineWidth: 1.5)
        }
        let r = CGFloat(session.ballRadiusPx) * s
        if let snap = session.snapshot {
            if let a = snap.address {
                let c = pt(a)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r - 4, y: c.y - r - 4, width: 2 * r + 8, height: 2 * r + 8)),
                           with: .color(.green), lineWidth: 3)
            }
            if snap.track.count >= 2 {
                var p = Path()
                p.move(to: pt(snap.track[0]))
                for q in snap.track.dropFirst() { p.addLine(to: pt(q)) }
                ctx.stroke(p, with: .color(.yellow), lineWidth: 2)
            }
            if let b = snap.ball {
                let c = pt(b)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(.orange), lineWidth: 2)
            }
        }
        // Last putt's points.
        if let last = session.shots.first {
            for o in last.report.points {
                let c = pt(o.px)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)),
                         with: .color(last.report.measurement == nil ? .red : .yellow))
            }
        }
    }
}

/// Control-window section that opens the test screen.
struct PuttTestPanel: View {
    @ObservedObject var cameras: CameraInventory
    @State private var selectedCamera = ""
    @State private var controller: PuttTestController?
    @State private var setup: MatSetupController?
    @State private var message = ""

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                // Owner, build 79: one button starts everything (the TV and the live feed and
                // stats window); players, courses, games and stats are handled on the TV from there.
                HStack(spacing: 16) {
                    Button { open() } label: {
                        Label("Launch app", systemImage: "play.fill")
                            .font(.system(size: 22, weight: .bold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedCamera.isEmpty || cameras.status != .authorized || controller != nil)
                    Text(controller != nil ? "Running: the green is on the TV." : "Opens the green on the TV and the live camera and stats window.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Text("""
                Players, courses, games and stats are all on the TV once it's open. Needs the lens calibration and \
                Mat setup below for this camera. Keep the mat clear while it starts, set a ball down, wait for \
                "Ready", putt. Every putt is saved as a shot bundle in the shots folder.
                """)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Camera", selection: $selectedCamera) {
                        ForEach(cameras.cameras) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 360)
                    Button("Open shots folder") {
                        try? FileManager.default.createDirectory(at: PuttTestSession.shotsFolder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(PuttTestSession.shotsFolder)
                    }
                    Spacer()
                }
                if !message.isEmpty { Text(message).foregroundColor(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        .onAppear { if selectedCamera.isEmpty { selectedCamera = cameras.cameras.first?.id ?? "" } }
        .onReceive(NotificationCenter.default.publisher(for: .puttSetupFromTV)) { n in
            runSetup(cameraID: n.object as? String ?? selectedCamera)
        }
        .onChange(of: cameras.cameras.map(\.id)) { ids in
            if !ids.contains(selectedCamera) { selectedCamera = ids.first ?? "" }
        }
    }

    private func open() {
        controller = PuttTestController.start(cameraID: selectedCamera) { controller = nil }
        controller?.play.openTV()
        message = controller == nil ? "Couldn't open the camera." : ""
    }

    /// From the TV's Setup card: Mat setup with the saved mat's layout (click the marks on the Mac),
    /// then the putt test and the TV again.
    private func runSetup(cameraID id: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)  // let the putt test's camera stop
            guard let mat = CalibrationStore.allMats(cameraID: id).max(by: { $0.checkedAt < $1.checkedAt }) else {
                message = "No saved mat for this camera yet: set it up in Mat setup above first."
                reopen(cameraID: id)
                return
            }
            setup = MatSetupController.start(cameraID: id, layout: mat.layout, style: mat.style) {
                setup = nil
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    reopen(cameraID: id)
                }
            }
            if setup == nil {
                message = "Couldn't open the camera for Mat setup."
                reopen(cameraID: id)
            }
        }
    }

    private func reopen(cameraID id: String) {
        selectedCamera = id
        controller = PuttTestController.start(cameraID: id) { controller = nil }
        controller?.play.openTV()
        message = controller == nil ? "Couldn't open the camera." : message
    }
}

extension Notification.Name {
    /// The TV's Setup card asked for Mat setup (object: camera ID).
    static let puttSetupFromTV = Notification.Name("PuttInWork.setupFromTV")
}
