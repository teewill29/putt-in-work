import AppKit
import AVFoundation
import PuttCore
import SwiftUI

/// Where the checkerboard goes on the Mac's screen. Squares are whole device pixels.
struct ScreenBoardLayout {
    static let squaresAcross = 10, squaresDown = 7  // 9×6 inner corners
    let squarePx: Int
    let scale: CGFloat
    /// Physical square size, from the display's reported size. Only the board pose depends on
    /// it, not the lens, so an imprecise value doesn't hurt the calibration.
    let squareSizeM: Double
    let physicalKnown: Bool

    init(screen: NSScreen) {
        scale = screen.backingScaleFactor
        let wPx = screen.frame.width * scale, hPx = screen.frame.height * scale
        // One square of white margin all round: 12 × 9 squares.
        squarePx = Int(min(wPx / CGFloat(Self.squaresAcross + 2), hPx / CGFloat(Self.squaresDown + 2)))
        if let mm = Displays.physicalSizeMM(of: screen) {
            squareSizeM = Double(CGFloat(squarePx) / (wPx / mm.width)) / 1000
            physicalKnown = true
        } else {
            squareSizeM = 0.02
            physicalKnown = false
        }
    }
}

/// Plain white screen with the board in the middle.
final class CheckerboardView: NSView {
    let layout: ScreenBoardLayout
    var caption = "" { didSet { needsDisplay = true } }

    init(frame: NSRect, layout: ScreenBoardLayout) {
        self.layout = layout
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        let sq = CGFloat(layout.squarePx) / layout.scale
        let w = sq * CGFloat(ScreenBoardLayout.squaresAcross), h = sq * CGFloat(ScreenBoardLayout.squaresDown)
        // Snap the origin to device pixels so every edge is sharp.
        let ox = (((bounds.width - w) / 2) * layout.scale).rounded(.down) / layout.scale
        let oy = (((bounds.height - h) / 2) * layout.scale).rounded(.down) / layout.scale
        NSColor.black.setFill()
        for j in 0..<ScreenBoardLayout.squaresDown {
            for i in 0..<ScreenBoardLayout.squaresAcross where (i + j) % 2 == 0 {
                NSRect(x: ox + CGFloat(i) * sq, y: oy + CGFloat(j) * sq, width: sq, height: sq).fill()
            }
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.gray]
        (caption as NSString).draw(at: NSPoint(x: 12, y: bounds.height - 22), withAttributes: attrs)
    }
}

/// Borderless window covering a whole screen, above the menu bar, that can take key presses.
final class FullScreenWindow: NSWindow {
    static func make(screen: NSScreen) -> FullScreenWindow {
        let w = FullScreenWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.setFrame(screen.frame, display: false)
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        w.backgroundColor = .black
        return w
    }

    /// Shows a SwiftUI view filling the window. The hosting view must not size the window to
    /// its content (by default it does, which pushed the TV view onto the Mac's screen).
    func show<V: View>(_ view: V, on screen: NSScreen) {
        let host = NSHostingView(rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: screen.frame.size)
        host.autoresizingMask = [.width, .height]
        contentView = host
        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Never let AppKit move or resize it off its screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Owns the calibration windows and the key handling. Keys (keyboard or clicker):
/// Return / Page Down = calibrate (or close when finished), Esc = cancel,
/// Delete / Page Up / R = start over.
@MainActor
final class CalibrationController {
    let session: CalibrationSession
    private var boardWindow: FullScreenWindow?
    private var tvWindow: FullScreenWindow?
    private var boardView: CheckerboardView?
    private var keyMonitor: Any?
    private var captionTimer: Timer?
    private let onClose: () -> Void

    /// Where the checkerboard is shown.
    enum BoardSource {
        /// Drawn full screen on the Mac's built-in display; progress on the TV.
        case macScreen
        /// An image on a tablet (or any other flat screen) held under the camera. The Mac stays
        /// put; progress fills the TV, or the Mac's screen if there's no TV.
        case otherScreen
    }

    static func start(cameraID: String, fisheye: Bool, board: BoardSource,
                      onClose: @escaping () -> Void) -> CalibrationController? {
        switch board {
        case .macScreen:
            guard let boardScreen = Displays.builtIn ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
            let layout = ScreenBoardLayout(screen: boardScreen)
            guard let session = CalibrationSession(cameraID: cameraID, board: .standard(squareSizeM: layout.squareSizeM),
                                                   fisheye: fisheye) else { return nil }
            let c = CalibrationController(session: session, onClose: onClose)
            c.open(boardScreen: boardScreen, layout: layout)
            return c
        case .otherScreen:
            guard let screen = Displays.external ?? Displays.builtIn ?? NSScreen.main else { return nil }
            // The square size on a tablet isn't known. It only affects each view's board pose,
            // never the lens, so a nominal value is recorded.
            guard let session = CalibrationSession(cameraID: cameraID, board: .standard(squareSizeM: 0.02),
                                                   fisheye: fisheye) else { return nil }
            let c = CalibrationController(session: session, onClose: onClose)
            c.openFeedbackOnly(on: screen)
            return c
        }
    }

    private init(session: CalibrationSession, onClose: @escaping () -> Void) {
        self.session = session
        self.onClose = onClose
    }

    private func open(boardScreen: NSScreen, layout: ScreenBoardLayout) {
        if let tv = Displays.external, tv != boardScreen {
            let w = FullScreenWindow.make(screen: tv)
            w.show(CalibrationTVView(session: session), on: tv)
            w.orderFrontRegardless()
            tvWindow = w
        }
        let w = FullScreenWindow.make(screen: boardScreen)
        let v = CheckerboardView(frame: NSRect(origin: .zero, size: boardScreen.frame.size), layout: layout)
        w.contentView = v
        w.makeKeyAndOrderFront(nil)
        boardWindow = w
        boardView = v
        NSCursor.hide()
        begin()
    }

    private func openFeedbackOnly(on screen: NSScreen) {
        let w = FullScreenWindow.make(screen: screen)
        w.show(CalibrationTVView(session: session), on: screen)
        w.makeKeyAndOrderFront(nil)
        tvWindow = w
        begin()
    }

    private func begin() {
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.handle(e) ? nil : e
        }
        captionTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateCaption() }
        }
        session.start()
        updateCaption()
    }

    private func handle(_ e: NSEvent) -> Bool {
        switch Int(e.keyCode) {
        case 36, 76, 121:  // Return, keypad Enter, Page Down
            if session.phase == .collecting { session.calibrate() } else if case .fitting = session.phase {} else { close() }
        case 53:  // Esc
            close()
        case 51, 117, 116, 15:  // Delete, Forward Delete, Page Up, R
            session.restart()
        default:
            return false
        }
        updateCaption()
        return true
    }

    private func updateCaption() {
        guard boardView != nil else { return }
        let s = session.snapshot
        let base = "Lens calibration · \(s.viewCount) views · coverage \(Int((coverage(s) * 100).rounded()))% · Return = calibrate · Esc = cancel · R = start over"
        switch session.phase {
        case .fitting: boardView?.caption = "Calibrating…"
        case .done(let summary, _, _): boardView?.caption = "Saved. " + summary.replacingOccurrences(of: "\n", with: " · ") + " · Return = close"
        case .failed(let why): boardView?.caption = why.replacingOccurrences(of: "\n", with: " · ") + " · R = start over · Esc = close"
        default: boardView?.caption = tvWindow == nil ? base + " · no TV found: listen for the click on each view" : base
        }
    }

    private func coverage(_ s: CalibrationSnapshot) -> Double {
        s.coveredCells.isEmpty ? 0 : Double(s.coveredCells.filter { $0 }.count) / Double(s.coveredCells.count)
    }

    func close() {
        session.stop()
        captionTimer?.invalidate()
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        if boardView != nil { NSCursor.unhide() }
        boardWindow?.orderOut(nil)
        tvWindow?.orderOut(nil)
        boardWindow = nil
        tvWindow = nil
        onClose()
    }
}

// MARK: TV

/// Camera preview with the detected board, coverage grid and big status text.
struct CalibrationTVView: View {
    @ObservedObject var session: CalibrationSession

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                let s = session.snapshot
                let rect = AVMakeRect(aspectRatio: s.imageSize, insideRect: CGRect(origin: .zero, size: geo.size))
                ZStack(alignment: .topLeading) {
                    CameraPreview(session: session.source.captureSession)
                    coverageGrid(s, in: rect)
                    corners(s, in: rect)
                }
            }
        }
        .background(Color.black)
        .foregroundColor(.white)
    }

    private var header: some View {
        let s = session.snapshot
        let cov = s.coveredCells.isEmpty ? 0 : Double(s.coveredCells.filter { $0 }.count) / Double(s.coveredCells.count)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("LENS CALIBRATION").font(.system(size: 34, weight: .heavy))
                Spacer()
                Text("\(s.viewCount) views   \(Int((cov * 100).rounded()))% covered")
                    .font(.system(size: 44, weight: .bold).monospacedDigit())
            }
            Text(hint).font(.system(size: 40, weight: .semibold)).foregroundColor(hintColor)
                .lineLimit(5).minimumScaleFactor(0.5)
            Text("\(session.cameraLine)   detection \(Int(s.detectMs)) ms   motion \(motionText(s)) px/s (still below \(Int(session.config.stillMaxSpeedPxPerSec)))   Return = calibrate · Esc = cancel · R = start over")
                .font(.system(size: 20)).foregroundColor(.gray)
                .lineLimit(2)
        }
        .padding(.horizontal, 36).padding(.vertical, 22)
    }

    private func motionText(_ s: CalibrationSnapshot) -> String {
        guard let m = s.motionPxPerSec, m.isFinite else { return "–" }
        return String(Int(m.rounded()))
    }

    private var hint: String {
        switch session.phase {
        case .starting: return "Starting camera…"
        case .fitting: return "Calibrating…"
        case .done(let summary, _, _): return "Saved.\n" + summary
        case .failed(let why): return why
        case .collecting: break
        }
        let s = session.snapshot
        let now: String
        switch s.observation {
        case .noBoard: now = "Show the whole checkerboard to the camera."
        case .moving: now = "Hold still. Brace your arms if this doesn't change."
        case .holding(let p): now = "Hold still… \(Int((p * 100).rounded()))%"
        case .capture: now = "Got it."
        case .alreadyHave: now = "Got this one. Move or tilt to a new position."
        case .full: now = "Enough views."
        }
        let pressedEarly = session.notReadyAt.map { Date().timeIntervalSince($0) < 3 } ?? false
        return now + "\n" + (pressedEarly ? "NOT READY YET. " : "") + Self.need(s.status)
    }

    /// What's still missing before Return calibrates.
    static func need(_ status: CalibrationViewCollector.Status) -> String {
        switch status {
        case .needViews(let have, let need): return "Views: \(have) of \(need). Keep going."
        case .needCoverage(let c): return "Coverage \(Int((c * 100).rounded()))%, need 85%: get the board into the red areas."
        case .needTilt(let lr, let tb, let need):
            return "Tilt more: tilted left/right \(min(lr, need)) of \(need), tilted toward/away \(min(tb, need)) of \(need). Tip the board (or phone) about 30°."
        case .ready: return "Ready: press Return to calibrate, or add more views."
        }
    }

    private var hintColor: Color {
        switch session.phase {
        case .done(_, let q, _): return q == .good ? .green : .yellow
        case .failed: return .red
        default:
            if case .holding = session.snapshot.observation { return .yellow }
            return session.snapshot.status == .ready ? .green : .white
        }
    }

    private func coverageGrid(_ s: CalibrationSnapshot, in rect: CGRect) -> some View {
        let cols = session.gridCols, rows = session.gridRows
        let cw = rect.width / CGFloat(cols), ch = rect.height / CGFloat(rows)
        return ZStack(alignment: .topLeading) {
            ForEach(0..<(cols * rows), id: \.self) { i in
                let covered = i < s.coveredCells.count && s.coveredCells[i]
                Rectangle()
                    .fill(covered ? Color.green.opacity(0.18) : Color.red.opacity(0.10))
                    .overlay(Rectangle().stroke(covered ? Color.green.opacity(0.5) : Color.red.opacity(0.6), lineWidth: 2))
                    .frame(width: cw, height: ch)
                    .offset(x: rect.minX + CGFloat(i % cols) * cw, y: rect.minY + CGFloat(i / cols) * ch)
            }
        }
        .allowsHitTesting(false)
    }

    private func corners(_ s: CalibrationSnapshot, in rect: CGRect) -> some View {
        let sx = rect.width / max(1, s.imageSize.width), sy = rect.height / max(1, s.imageSize.height)
        let color: Color = s.observation == .capture ? .green : (s.observation == .moving ? .orange : .yellow)
        return Path { p in
            for c in s.cornersPx {
                // Pixel (0, 0)'s center is at 0, 0: shift by half a pixel into view space.
                let x = rect.minX + (c.x + 0.5) * sx, y = rect.minY + (c.y + 0.5) * sy
                p.addEllipse(in: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
            }
        }
        .fill(color)
        .allowsHitTesting(false)
    }
}

/// AVCaptureVideoPreviewLayer in SwiftUI. Not mirrored, so it lines up with the analyzed frames.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewView {
        let v = PreviewView(frame: .zero)
        v.previewLayer.session = session
        return v
    }

    func updateNSView(_ v: PreviewView, context: Context) { v.fixMirroring() }

    final class PreviewView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer()
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            previewLayer.videoGravity = .resizeAspect
            layer?.addSublayer(previewLayer)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func layout() {
            super.layout()
            previewLayer.frame = bounds
            fixMirroring()
        }

        func fixMirroring() {
            guard let c = previewLayer.connection, c.isVideoMirroringSupported else { return }
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = false
        }
    }
}
