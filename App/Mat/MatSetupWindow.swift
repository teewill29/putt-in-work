import AppKit
import AVFoundation
import PuttCore
import SwiftUI

/// Mat setup (TRACKING.md section 3): the camera picture on the Mac's screen; the golfer clicks
/// each reference mark in order (tape crosses, or the putting mat's printed line crossings), the
/// app measures its exact center, then fits the mat and camera pose.
@MainActor
final class MatSetupSession: ObservableObject {
    enum Phase: Equatable {
        case starting
        /// Camera view only, for placing the crosses (no distances yet).
        case placing
        case clicking
        case measuring
        case solved
        case saved(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .starting
    @Published private(set) var preview: CGImage?
    @Published private(set) var imageSize = CGSize(width: 1920, height: 1080)
    @Published private(set) var crosses: [Vec2] = []
    @Published private(set) var message = ""
    @Published private(set) var result: MatCalibration?
    @Published private(set) var cameraLine = ""

    /// Nil: camera view only, for placing the crosses.
    let layout: MarkerLayout?
    let style: MarkerStyle
    /// Click order.
    let labels: [String]
    let shortLabels: [String]
    let source: LiveFrameSource
    private let grabber = MatFrameGrabber()
    private let cameraID: String
    private let cameraName: String
    private var lens: LensCalibration?

    var count: Int { labels.count }

    init?(cameraID: String, layout: MarkerLayout?, style: MarkerStyle) {
        guard let device = AVCaptureDevice(uniqueID: cameraID) else { return nil }
        let n = layout?.positions.count ?? (style == .tapeCrosses ? MatCalibration.labels.count : 0)
        if style == .tapeCrosses, n != MatCalibration.labels.count { return nil }
        self.cameraID = cameraID
        cameraName = device.localizedName
        self.layout = layout
        self.style = style
        labels = style.labels(count: n)
        shortLabels = style.shortLabels(count: n)
        source = LiveFrameSource(device: device)
    }

    var nextLabel: String? { crosses.count < count ? labels[crosses.count] : nil }

    private var markName: String { style == .printedMat ? "mark" : "cross" }

    func start() {
        grabber.onPreview = { [weak self] cg, w, h in
            Task { @MainActor in self?.showPreview(cg, w, h) }
        }
        let grabber = self.grabber
        source.discardsLateFrames = true
        source.onFrame = { grabber.frameArrived($0) }
        do {
            try source.start()
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        cameraLine = "\(cameraName), \(source.mode?.description ?? "?")"
    }

    func stop() {
        source.onFrame = nil
        source.stop()
    }

    private func showPreview(_ cg: CGImage, _ w: Int, _ h: Int) {
        preview = cg
        imageSize = CGSize(width: w, height: h)
        guard phase == .starting else { return }
        if layout == nil {
            phase = .placing
            switch style {
            case .tapeCrosses:
                message = "Put each cross inside its yellow box: the whole cross on black blanket, nothing else of the room in the picture. "
                    + "A → B is the putting direction. Then measure the 10 distances and type them in."
            case .printedMat:
                message = "Move the camera until both printed lines run across the picture, left to right, with the ball's spot "
                    + "near the left edge and at least two foot marks (ideally the three just past the ball) well inside the picture. "
                    + "Nothing of the arm, desk or your feet on the mat in view. Then measure and type in the distances."
            }
            return
        }
        guard let cal = CalibrationStore.load(cameraID: cameraID, width: w, height: h), cal.isUsable else {
            phase = .failed("No usable lens calibration for this camera at \(w)×\(h). Do the lens calibration first.")
            return
        }
        lens = cal
        phase = .clicking
        message = style == .printedMat
            ? "Click where each foot mark crosses a line. Top line first, starting with the mark nearest the ball. Click the \(labels[0])."
            : "Click the middle of cross A."
    }

    func click(at p: CGPoint) {
        guard phase == .clicking, let label = nextLabel else { return }
        let guess = Vec2(Double(p.x), Double(p.y))
        // Printed marks on the two lines are only about 2 in apart (60–90 px), so "same mark" must be
        // much tighter there than for tape crosses spaced a foot or more apart.
        let samePx = style == .printedMat ? 20.0 : 80.0
        if let i = crosses.firstIndex(where: { ($0 - guess).length < samePx }) {
            message = "That's the \(labels[i]) again. Click the \(label)."
            return
        }
        phase = .measuring
        message = "Measuring the \(label)…"
        grabber.measureCrosses(near: [guess], lens: lens?.intrinsics, config: style.finderConfig) { [weak self] results in
            Task { @MainActor in self?.measured(results[0], label: label) }
        }
    }

    private func measured(_ r: Result<(center: Vec2, spreadPx: Double), PuttError>, label: String) {
        guard phase == .measuring else { return }
        phase = .clicking
        switch r {
        case .failure(let e):
            message = "\(e.description) Click the middle of the \(label)."
        case .success(let m):
            if let i = crosses.firstIndex(where: { ($0 - m.center).length < 6 }) {
                message = "That found the \(labels[i]) again. Click right on the \(label)."
                return
            }
            crosses.append(m.center)
            let shaky = m.spreadPx > 0.6 ? String(format: " (picture moved %.1f px between frames: is the tripod steady?)", m.spreadPx) : ""
            if let next = nextLabel {
                message = "Found the \(label)\(shaky). Click the \(next)."
            } else {
                solve(note: shaky)
            }
        }
    }

    private func solve(note: String) {
        guard let lens, let layout else { return }
        switch MatCalibration.solve(layout: layout, crossesPx: crosses, lens: lens.intrinsics, lensCreatedAt: lens.createdAt,
                                    cameraID: cameraID, cameraName: cameraName, createdAt: Date()) {
        case .failure(let e):
            message = e.description + " Press Delete to undo clicks."
        case .success(var m):
            m.markerStyle = style
            result = m
            phase = .solved
            var lines = [Self.summary(m)]
            if let before = CalibrationStore.loadMat(cameraID: cameraID, width: m.width, height: m.height),
               m.heightChange(from: before) > MatCalibration.zoomSuspectFraction {
                let was: String = MeasuredLength.feetInchesText(meters: before.cameraHeightM)
                lines.append("WARNING: last setup put the camera at \(was). If you didn't move it, the camera's picture "
                             + "zoomed (the iPhone can reconnect cropped) and distances would be wrong. "
                             + "Quit Putt In Work, reopen it and set the marks again.")
            }
            switch m.quality {
            case .good:
                lines.append("Return saves it.")
            case .fair:
                lines.append("Usable, but a distance is probably off by about 1/8 in, or a \(markName) was clicked out of order. "
                             + "Return saves anyway; re-measuring is better.")
            case .poor:
                lines.append("The \(markName)s don't match the distances. Check the click order ("
                             + labels.joined(separator: ", ") + ") and re-measure. Delete undoes the last click.")
            }
            if !note.isEmpty { lines.append(note) }
            message = lines.joined(separator: "\n")
        }
    }

    static func summary(_ m: MatCalibration) -> String {
        String(format: "Camera height %@ above the mat, tilted %.1f° from straight down. Marks fit within %.2f px (%@).",
               MeasuredLength.feetInchesText(meters: m.cameraHeightM), Units.degrees(fromRadians: m.tiltRad),
               m.reprojectionRmsPx, m.quality.rawValue)
    }

    func undo() {
        guard phase == .clicking || phase == .solved, !crosses.isEmpty else { return }
        crosses.removeLast()
        result = nil
        phase = .clicking
        message = "Click the \(nextLabel ?? labels.first ?? "first mark")."
    }

    func save() {
        guard phase == .solved, let m = result, m.quality.usable else { return }
        do {
            let url = try CalibrationStore.saveMat(m)
            phase = .saved(url.path)
            message = "Saved. " + Self.summary(m) + "\nReturn or Esc closes."
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

/// The window. Not full screen: it's clicked with the trackpad.
@MainActor
final class MatSetupController {
    let session: MatSetupSession
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var closeObserver: NSObjectProtocol?
    private let onClose: () -> Void
    private var closed = false

    static func start(cameraID: String, layout: MarkerLayout?, style: MarkerStyle,
                      onClose: @escaping () -> Void) -> MatSetupController? {
        guard let session = MatSetupSession(cameraID: cameraID, layout: layout, style: style) else { return nil }
        let c = MatSetupController(session: session, onClose: onClose)
        c.open()
        return c
    }

    private init(session: MatSetupSession, onClose: @escaping () -> Void) {
        self.session = session
        self.onClose = onClose
    }

    private func open() {
        let screen = Displays.builtIn ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let w = NSWindow(contentRect: visible.insetBy(dx: visible.width * 0.03, dy: visible.height * 0.03),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Mat setup"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: MatSetupView(session: session))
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
        case 36, 76, 121:  // Return, keypad Enter, Page Down
            if case .saved = session.phase { close() } else { session.save() }
        case 53:  // Esc
            close()
        case 51, 117, 116:  // Delete, Forward Delete, Page Up
            session.undo()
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

struct MatSetupView: View {
    @ObservedObject var session: MatSetupSession

    /// Where the diagram puts each cross, as fractions of the picture.
    static let zones: [CGPoint] = [
        CGPoint(x: 0.09, y: 0.15), CGPoint(x: 0.91, y: 0.15), CGPoint(x: 0.91, y: 0.85),
        CGPoint(x: 0.09, y: 0.85), CGPoint(x: 0.50, y: 0.15),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline)
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(headlineColor)
            Text(session.message)
                .font(.system(size: 17))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            picture
            Text("Click = the next mark · Delete = undo · Return = save · Esc = close · \(session.cameraLine)")
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(minWidth: 800, minHeight: 560)
    }

    private var headline: String {
        switch session.phase {
        case .starting: return "Opening the camera…"
        case .placing: return session.style == .printedMat ? "Camera view: line up the mat" : "Camera view: place the crosses"
        case .clicking, .measuring: return "Click the \(session.nextLabel ?? "")"
        case .solved: return session.result?.quality.usable == true ? "Mat solved: Return to save" : "Doesn't fit: check and redo"
        case .saved: return "Mat saved"
        case .failed(let why): return why
        }
    }

    private var headlineColor: Color {
        switch session.phase {
        case .failed: return .red
        case .solved: return session.result?.quality == .good ? .green : (session.result?.quality == .fair ? .orange : .red)
        case .saved: return .green
        default: return .primary
        }
    }

    private var picture: some View {
        GeometryReader { geo in
            let iw = max(session.imageSize.width, 1), ih = max(session.imageSize.height, 1)
            let s = min(geo.size.width / iw, geo.size.height / ih)
            let w = iw * s, h = ih * s
            ZStack(alignment: .topLeading) {
                if let img = session.preview {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: w, height: h)
                } else {
                    Color.black.frame(width: w, height: h)
                }
                Canvas { ctx, size in
                    draw(&ctx, scale: s, size: size)
                }
                .frame(width: w, height: h)
                .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { loc in
                session.click(at: CGPoint(x: loc.x / s, y: loc.y / s))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, scale s: CGFloat, size: CGSize) {
        let found = session.crosses
        // Suggested spots for the crosses still to place.
        let placing = session.phase == .placing
        for (i, z) in Self.zones.enumerated() where i >= found.count && session.style == .tapeCrosses {
            let c = CGPoint(x: z.x * size.width, y: z.y * size.height)
            let r: CGFloat = size.width * 0.05
            let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(.yellow.opacity(placing || i == found.count ? 0.9 : 0.35)),
                       style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            ctx.draw(Text(MatCalibration.labels[i]).font(.system(size: 22, weight: .bold)).foregroundColor(.yellow.opacity(0.8)),
                     at: CGPoint(x: rect.minX + 14, y: rect.minY + 16))
        }
        for (i, p) in found.enumerated() {
            let c = CGPoint(x: p.x * s, y: p.y * s)
            var path = Path()
            path.move(to: CGPoint(x: c.x - 18, y: c.y)); path.addLine(to: CGPoint(x: c.x + 18, y: c.y))
            path.move(to: CGPoint(x: c.x, y: c.y - 18)); path.addLine(to: CGPoint(x: c.x, y: c.y + 18))
            path.addEllipse(in: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20))
            ctx.stroke(path, with: .color(.green), lineWidth: 2)
            ctx.draw(Text(i < session.shortLabels.count ? session.shortLabels[i] : "").font(.system(size: 26, weight: .heavy)).foregroundColor(.green),
                     at: CGPoint(x: c.x + 28, y: c.y - 24))
        }
        if found.count >= 2 {
            // The putting direction, A → B.
            let a = CGPoint(x: found[0].x * s, y: found[0].y * s), b = CGPoint(x: found[1].x * s, y: found[1].y * s)
            var line = Path()
            line.move(to: a)
            line.addLine(to: b)
            ctx.stroke(line, with: .color(.green.opacity(0.5)), style: StrokeStyle(lineWidth: 2, dash: [10, 8]))
        }
    }
}
