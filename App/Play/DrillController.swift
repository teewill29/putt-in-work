import AppKit
import PuttCore
import SwiftUI

/// The distance drill (SPEC.md "Distance drill", Phase 1): each putt the camera measures is
/// replayed on a flat virtual green on the TV with the hole at the target distance. Shots and
/// the tracker's state come from the putt test session, which keeps doing everything else
/// (live picture, shot bundles, tape readings) on the Mac.
@MainActor
final class DrillController: ObservableObject {
    enum ModeChoice: String, CaseIterable, Identifiable {
        case fixed = "Same distance"
        case ladder = "Ladder 3–30 ft"
        case random = "Random 5–25 ft"
        var id: String { rawValue }
    }

    @Published var modeChoice: ModeChoice = .fixed { didSet { if modeChoice != oldValue { applyMode() } } }
    @Published private(set) var holeTargetM: Double
    @Published private(set) var stimpFt: Double
    @Published private(set) var lastPutt: DrillPutt?
    @Published private(set) var rejection: String?
    @Published private(set) var rolling = false
    @Published private(set) var trackerState: BallTracker.State?
    @Published private(set) var stats: DrillStats?
    @Published private(set) var isOpen = false
    @Published private(set) var screenNote = ""

    private var drill: DistanceDrill
    private var renderer: SceneKitGreen?
    private(set) var window: NSWindow?
    private var resetPending = false

    init() {
        let d = UserDefaults.standard
        let fixedFt = d.double(forKey: "drill.fixedFt") > 0 ? d.double(forKey: "drill.fixedFt") : 10
        let stimp = d.double(forKey: "drill.stimpFt") > 0 ? d.double(forKey: "drill.stimpFt") : 10
        drill = DistanceDrill(mode: .fixed(distanceM: Units.meters(fromFeet: fixedFt)), stimpFt: stimp,
                              seed: UInt64(Date().timeIntervalSince1970))
        stimpFt = stimp
        holeTargetM = drill.currentTargetM
    }

    // MARK: Window

    func openTV() {
        guard window == nil else { window?.orderFront(nil); return }
        let r = SceneKitGreen()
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
        let hud = NSHostingView(rootView: TVHUD(drill: self))
        hud.frame = container.bounds
        hud.autoresizingMask = [.width, .height]
        container.addSubview(hud)
        w.contentView = container
        w.orderFront(nil)
        window = w
        isOpen = true
        r.setUp(targetM: drill.currentTargetM, stimpFt: stimpFt)
        holeTargetM = drill.currentTargetM
    }

    func closeTV() {
        window?.orderOut(nil)
        window?.close()
        window = nil
        renderer = nil
        isOpen = false
        rolling = false
        screenNote = ""
    }

    // MARK: Input from the tracker

    func trackerStateChanged(_ s: BallTracker.State) {
        let was = trackerState
        trackerState = s
        if s == .ready, was != .ready { rejection = nil }
        // A new ball down after a putt: next hole.
        if s == .ready, was != .ready, resetPending {
            if rolling { return }
            newHole()
        }
    }

    func shot(_ report: ShotReport) {
        guard isOpen, let r = renderer else { return }
        guard let m = report.measurement else {
            rejection = report.rejection ?? "Re-hit: that putt couldn't be read."
            return
        }
        if rolling { return }
        rejection = nil
        let putt = drill.play(m)
        rolling = true
        resetPending = true
        r.play(putt) { [weak self] in
            guard let self else { return }
            self.rolling = false
            self.lastPutt = putt
            self.stats = self.drill.stats
            if self.trackerState == .ready { self.newHole() }
        }
    }

    // MARK: Controls (Mac panel and keys)

    /// Next target now (Return / Page Down).
    func skip() {
        guard !rolling else { return }
        if resetPending { newHole(); return }
        drill.advance()
        newHole()
    }

    func changeTarget(byFt d: Double) {
        guard case .fixed = drill.mode, !rolling else { return }
        drill.nudgeFixedTarget(byM: Units.meters(fromFeet: d))
        UserDefaults.standard.set(Units.feet(fromMeters: drill.currentTargetM).rounded(), forKey: "drill.fixedFt")
        newHole()
    }

    var canChangeTarget: Bool { modeChoice == .fixed }

    func changeStimp(by d: Double) { setStimp(stimpFt + d) }

    func setStimp(_ v: Double) {
        guard !rolling else { return }
        stimpFt = min(30, max(4, (v * 2).rounded() / 2))
        drill.stimpFt = stimpFt
        UserDefaults.standard.set(stimpFt, forKey: "drill.stimpFt")
        newHole()
    }

    func newSession() {
        drill.clearSession()
        stats = nil
        lastPutt = nil
        rejection = nil
        newHole()
    }

    private func applyMode() {
        switch modeChoice {
        case .fixed:
            let ft = UserDefaults.standard.double(forKey: "drill.fixedFt")
            drill.mode = .fixed(distanceM: Units.meters(fromFeet: ft > 0 ? ft : 10))
        case .ladder:
            drill.mode = .standardLadder
        case .random:
            drill.mode = .random(minM: Units.meters(fromFeet: 5), maxM: Units.meters(fromFeet: 25))
        }
        if !rolling { newHole() }
    }

    private func newHole() {
        resetPending = false
        holeTargetM = drill.currentTargetM
        renderer?.setUp(targetM: drill.currentTargetM, stimpFt: stimpFt)
    }

    // MARK: Text

    var targetText: String { "\(Int(Units.feet(fromMeters: holeTargetM).rounded())) ft" }

    var statusText: String {
        if rolling { return "Rolling…" }
        switch trackerState {
        case nil, .learning?: return "Learning the mat…"
        case .searching?: return "Place a ball"
        case .ready?: return "Ready"
        case .tracking?: return "Tracking…"
        }
    }

    var statusColor: Color {
        if rolling { return .yellow }
        switch trackerState {
        case .ready?: return .green
        case .tracking?: return .yellow
        default: return .white
        }
    }

    /// "7 in", "2 ft 3 in", rounded to the inch.
    static func lengthText(_ m: Double) -> String {
        let inches = Int(Units.inches(fromMeters: abs(m)).rounded())
        if inches < 12 { return "\(inches) in" }
        return inches % 12 == 0 ? "\(inches / 12) ft" : "\(inches / 12) ft \(inches % 12) in"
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

    static func startLineText(_ rad: Double) -> String {
        let deg = Units.degrees(fromRadians: rad)
        if abs(deg) < 0.05 { return "0.0°" }
        return String(format: "%.1f° %@", abs(deg), deg > 0 ? "L" : "R")
    }

    var statsLines: [String] {
        guard let s = stats else { return [] }
        var l = ["\(s.count) putt\(s.count == 1 ? "" : "s") · \(s.holed) holed",
                 "Avg leave " + Self.lengthText(s.averageLeaveM),
                 String(format: "Inside 3 ft %.0f%%", s.insideThreeFeet * 100)]
        if s.count >= 2 {
            l.append("Avg " + Self.lengthText(s.meanLongM) + (s.meanLongM >= 0 ? " long" : " short")
                     + " · spread ±" + Self.lengthText(s.longSpreadM))
            l.append(String(format: "Start line spread ±%.1f°", Units.degrees(fromRadians: s.startLineSpreadRad)))
        }
        return l
    }
}

/// Borderless full-screen window on the TV that can still take keys.
final class TVWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Numbers over the green, sized for reading from 8 ft (CLAUDE.md rule 9).
struct TVHUD: View {
    @ObservedObject var drill: DrillController

    var body: some View {
        GeometryReader { geo in
            let k = max(0.45, geo.size.height / 1080)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4 * k) {
                        Text(drill.targetText)
                            .font(.system(size: 120 * k, weight: .heavy, design: .rounded))
                        Text(String(format: "to the hole · stimp %g", drill.stimpFt))
                            .font(.system(size: 30 * k, weight: .semibold))
                            .opacity(0.85)
                        Text(drill.statusText)
                            .font(.system(size: 46 * k, weight: .heavy))
                            .foregroundColor(drill.statusColor)
                            .padding(.top, 8 * k)
                    }
                    .padding(24 * k)
                    .background(RoundedRectangle(cornerRadius: 20 * k).fill(Color.black.opacity(0.45)))
                    Spacer()
                    if !drill.statsLines.isEmpty {
                        VStack(alignment: .trailing, spacing: 6 * k) {
                            ForEach(drill.statsLines, id: \.self) { Text($0) }
                        }
                        .font(.system(size: 32 * k, weight: .semibold))
                        .padding(24 * k)
                        .background(RoundedRectangle(cornerRadius: 20 * k).fill(Color.black.opacity(0.45)))
                    }
                }
                Spacer()
                HStack {
                    Spacer()
                    card(k)
                    Spacer()
                }
            }
            .foregroundColor(.white)
            .padding(36 * k)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder private func card(_ k: CGFloat) -> some View {
        if let r = drill.rejection {
            Text(r)
                .font(.system(size: 48 * k, weight: .heavy))
                .foregroundColor(Color(red: 1, green: 0.45, blue: 0.4))
                .multilineTextAlignment(.center)
                .padding(28 * k)
                .background(RoundedRectangle(cornerRadius: 22 * k).fill(Color.black.opacity(0.65)))
        } else if let p = drill.lastPutt, !drill.rolling {
            VStack(spacing: 12 * k) {
                Text(DrillController.resultText(p))
                    .font(.system(size: 76 * k, weight: .heavy, design: .rounded))
                    .foregroundColor(DrillController.resultColor(p))
                HStack(spacing: 44 * k) {
                    stat("Ball speed", String(format: "%.1f mph", p.launchSpeedMps * 2.236936), k)
                    stat("Start line", DrillController.startLineText(p.startLineRad), k)
                    stat("Rolled", DrillController.lengthText(p.rolledM), k)
                    stat("Hole", "\(Int(Units.feet(fromMeters: p.targetM).rounded())) ft", k)
                }
            }
            .padding(.horizontal, 40 * k)
            .padding(.vertical, 24 * k)
            .background(RoundedRectangle(cornerRadius: 22 * k).fill(Color.black.opacity(0.6)))
        }
    }

    private func stat(_ label: String, _ value: String, _ k: CGFloat) -> some View {
        VStack(spacing: 2 * k) {
            Text(value).font(.system(size: 50 * k, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 24 * k, weight: .medium)).opacity(0.75)
        }
    }
}

/// The drill's controls in the putt test window.
struct DrillPanel: View {
    @ObservedObject var drill: DrillController
    var matStimpFt: Double?

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    if drill.isOpen {
                        Button("Close green") { drill.closeTV() }
                    } else {
                        Button("Distance drill on the TV") { drill.openTV() }
                            .font(.system(size: 18, weight: .semibold))
                            .controlSize(.large)
                    }
                    Picker("", selection: $drill.modeChoice) {
                        ForEach(DrillController.ModeChoice.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 400)
                    .disabled(drill.rolling)
                    Spacer()
                }
                HStack(spacing: 10) {
                    Text("Hole").font(.headline)
                    Button("−") { drill.changeTarget(byFt: -1) }.disabled(!drill.canChangeTarget)
                    Text(drill.targetText).font(.system(size: 22, weight: .bold)).frame(minWidth: 60)
                    Button("+") { drill.changeTarget(byFt: 1) }.disabled(!drill.canChangeTarget)
                    Button("Next hole (Return)") { drill.skip() }
                    Divider().frame(height: 22)
                    Text("Green").font(.headline)
                    Button("−") { drill.changeStimp(by: -0.5) }
                    Text(String(format: "stimp %g", drill.stimpFt)).font(.system(size: 18, weight: .semibold)).frame(minWidth: 90)
                    Button("+") { drill.changeStimp(by: 0.5) }
                    if let m = matStimpFt {
                        Button(String(format: "Your mat (%.1f)", m)) { drill.setStimp(m) }
                            .help("Play at your mat's measured speed: the ball should stop on the TV where it stops on the mat.")
                    }
                    Button("New session") { drill.newSession() }
                    Spacer()
                }
                if !drill.statsLines.isEmpty {
                    Text(drill.statsLines.joined(separator: "  ·  ")).font(.callout)
                }
                if !drill.screenNote.isEmpty {
                    Text(drill.screenNote).font(.callout).foregroundColor(.secondary)
                }
                Text("↑/↓ = hole ±1 ft · ←/→ = green speed · Return or Page Down = next hole · B = check for ball")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}
