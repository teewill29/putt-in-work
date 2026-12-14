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
    @Published private(set) var stimpFt: Double = 10
    @Published private(set) var roi: PixelBox?
    @Published private(set) var ballRadiusPx = 20.0
    @Published private(set) var markers: [Vec2] = []

    let source: LiveFrameSource
    private let cameraID: String
    private let cameraName: String
    private var engine: PuttTestEngine?
    private var lens: LensIntrinsics?
    private var mat: MatCalibration?
    private var nextShot = 1
    private let sessionFolder: URL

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
        ballRadiusPx = tracker.ballRadiusPx
        markers = mat.crossesPx
        let engine = PuttTestEngine(tracker: tracker)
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

    func changeStimp(by d: Double) { stimpFt = min(14, max(6, stimpFt + d)) }

    private func showPreview(_ cg: CGImage, _ w: Int, _ h: Int) {
        preview = cg
        imageSize = CGSize(width: w, height: h)
    }

    private func showTiming(_ t: PuttTestEngine.Timing) {
        timingLine = String(format: "%.1f fps delivered (median %.1f) · %d dropped by macOS · %d gaps · %d skipped by tracker · %d frames",
                            t.deliveredFps, t.medianFps, t.dropped, t.gaps, t.skippedByTracker, t.frames)
    }

    private func update(_ events: [BallTracker.Event], _ snap: PuttTestEngine.Snapshot) {
        snapshot = snap
        for e in events {
            if case .shot(let report) = e { record(report) }
        }
    }

    private func record(_ report: ShotReport) {
        var saved: String?
        if let lens, let mat, let engine {
            let t = engine.latestTiming
            let bundle = ShotBundle(createdAt: Date(), appBuild: BuildInfo.summary, cameraName: cameraName,
                                    cameraMode: source.mode?.description ?? "?", deliveredFps: t?.deliveredFps,
                                    droppedFrames: t?.dropped, lens: lens, mat: mat, roi: engine.tracker.roi,
                                    ballRadiusPx: engine.tracker.ballRadiusPx, report: report)
            do {
                try FileManager.default.createDirectory(at: sessionFolder, withIntermediateDirectories: true)
                let name = String(format: "shot-%03d.json", nextShot)
                try bundle.jsonData().write(to: sessionFolder.appendingPathComponent(name), options: .atomic)
                saved = name
            } catch {
                problem = "Couldn't save the shot: \(error.localizedDescription)"
            }
        }
        shots.insert(ShotRow(id: nextShot, time: Date(), report: report, savedAs: saved), at: 0)
        nextShot += 1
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
        return String(format: "rolls %.1f ft on a stimp %.0f green", Units.feet(fromMeters: d), stimpFt)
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
        w.title = "Putt test"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: PuttTestView(session: session))
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w,
                                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.finish() }
        }
        w.makeKeyAndOrderFront(nil)
        window = w
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            return self.handle(e) ? nil : e
        }
        session.start()
    }

    private func handle(_ e: NSEvent) -> Bool {
        switch Int(e.keyCode) {
        case 53:  // Esc
            close()
        case 15:  // R
            session.relearn()
        case 126:  // Up arrow
            session.changeStimp(by: 1)
        case 125:  // Down arrow
            session.changeStimp(by: -1)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.statusText)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundColor(session.statusColor)
                Spacer()
                Button("Open shots folder") { session.openShotsFolder() }
            }
            if let p = session.problem {
                Text(p).font(.system(size: 17)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 16) {
                picture
                    .frame(minWidth: 500, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
                results
                    .frame(width: 430)
            }
            Text(session.timingLine).font(.system(.callout, design: .monospaced))
            Text("Esc = close · R = relearn the empty mat · ↑/↓ = green speed for the roll-out · \(session.cameraLine)")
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
                    Text(session.rollText(m.speedMps)).font(.system(size: 22))
                    Text(String(format: "%d points over %.2f s · scatter %.1f mm across, %.1f mm along",
                                m.pointCount, m.spanSec, m.lineRmsM * 1000, m.alongRmsM * 1000))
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

    private func line(_ row: ShotRow) -> String {
        let n = String(format: "#%-3d", row.id)
        guard let m = row.report.measurement else { return "\(n) re-hit (\(row.report.points.count) pts)" }
        return "\(n) " + PuttTestSession.speedText(m.speedMps).padding(toLength: 9, withPad: " ", startingAt: 0)
            + PuttTestSession.directionText(m.directionRad) + "  (\(m.pointCount) pts)"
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
        if let r = session.roi {
            let rect = CGRect(x: CGFloat(r.x) * s, y: CGFloat(r.y) * s, width: CGFloat(r.width) * s, height: CGFloat(r.height) * s)
            ctx.stroke(Path(rect), with: .color(.cyan.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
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
    @State private var message = ""

    var body: some View {
        GroupBox("Putt test (ball speed and start direction)") {
            VStack(alignment: .leading, spacing: 8) {
                Text("""
                Needs the lens calibration and Mat setup for this camera. Open it with the mat clear, wait for \
                "Put a ball on your spot", set a ball down, wait for "Ready", putt. Every putt is saved as a shot \
                bundle in the shots folder.
                """)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Camera", selection: $selectedCamera) {
                        ForEach(cameras.cameras) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 360)
                    Button("Open putt test") { open() }
                        .disabled(selectedCamera.isEmpty || cameras.status != .authorized || controller != nil)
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
        .onChange(of: cameras.cameras.map(\.id)) { ids in
            if !ids.contains(selectedCamera) { selectedCamera = ids.first ?? "" }
        }
    }

    private func open() {
        controller = PuttTestController.start(cameraID: selectedCamera) { controller = nil }
        message = controller == nil ? "Couldn't open the camera." : ""
    }
}
