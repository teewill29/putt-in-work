import PuttCore
import SwiftUI

/// What the in-play screen shows during a round, as plain values (the CI snapshot renders it too).
struct RoundHUDModel {
    var hole: Int
    var courseName: String
    var par: Int
    var distanceM: Double
    var playsLikeM: Double
    var riseM: Double
    var aimOffsetM: Double
    /// Putt number on this hole (1 for the first).
    var puttNumber: Int
    var toPar: Int
    var played: Int
    var stimpFt: Double
    var gimmeFt: Double
    /// Previous putt (this hole or the last), for the left tiles.
    var last: ShotNumbers?
    var lastHeadline: String
    var lastColor: Color
    var showHeadline: Bool
    var status: String
    var statusColor: Color
    var notice: String?
    var pinPoint: CGPoint?
    var slope: LieSlope
    var mapImage: CGImage?
    /// Mini map points as fractions of the map (0,0 top left).
    var mapBall: CGPoint?
    var mapCup: CGPoint?
    var mapAim: CGPoint?
    var mapPaths: [[CGPoint]]
    var gridOn: Bool
    var soundOn: Bool
    /// Who's putting, for the hole badge: "Player 1 (+3)".
    var playerName = ""
    /// Everyone's score with more than one player: "Tyler −1 · Ryan +2" (build 84).
    var standings: String?
}

/// Taps on the in-play screen; nil = inert (snapshot).
struct RoundHUDActions {
    var menu: () -> Void
    var scorecard: () -> Void
    var numbers: () -> Void
    var replay: () -> Void
    var grid: () -> Void
    var sound: () -> Void
    var pickUp: () -> Void
    var quit: () -> Void = {}
    var aimLeft: () -> Void
    var aimRight: () -> Void
    var aimReset: () -> Void
}

/// The in-play screen (owner's reference, Dec 16 2026): toolbar top left, the last putt's numbers
/// in tiles down the left, this putt's down the right, the hole badge top right, the distance over
/// the pin, a slope heat map of the green bottom right and aim chevrons bottom center.
struct RoundHUD: View {
    let m: RoundHUDModel
    var actions: RoundHUDActions?

    static let lime = CourseSelectView.lime

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack(alignment: .topLeading) {
                pinMarker(geo.size, k)
                VStack(alignment: .leading, spacing: 14 * k) {
                    toolbar(k)
                    lastTiles(k)
                    Spacer()
                    scoreChip(k)
                }
                .padding(.horizontal, 48 * k)
                .padding(.vertical, 38 * k)
                VStack(alignment: .trailing, spacing: 14 * k) {
                    holeBadge(k)
                    if let st = m.standings {
                        Text(st)
                            .font(TVFont.make(22 * k, .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.horizontal, 16 * k)
                            .padding(.vertical, 9 * k)
                            .frame(maxWidth: 432 * k, alignment: .trailing)
                            .background(Self.glass(10 * k))
                            .tvTap(act { $0.scorecard() })
                    }
                    nowTiles(k)
                    Spacer()
                    miniMap(k)
                }
                .padding(.horizontal, 48 * k)
                .padding(.vertical, 38 * k)
                .frame(width: geo.size.width, alignment: .trailing)
                VStack(spacing: 14 * k) {
                    conditionsChip(k)
                    if let n = m.notice {
                        banner(n, Color(red: 1, green: 0.45, blue: 0.4), k)
                    } else if m.showHeadline {
                        banner(m.lastHeadline, m.lastColor, k)
                            .transition(.opacity)
                    }
                    Spacer()
                    statusChip(k)
                    chevrons(k)
                }
                .padding(.vertical, 38 * k)
                .frame(width: geo.size.width)
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func act(_ f: @escaping (RoundHUDActions) -> Void) -> (() -> Void)? {
        guard let a = actions else { return nil }
        return { f(a) }
    }

    // MARK: Top left

    private func toolbar(_ k: CGFloat) -> some View {
        TVToolbar(items: [
            .init(symbol: "house.fill", label: "MENU", action: act { $0.menu() }),
            .init(symbol: "list.number", label: "CARD", action: act { $0.scorecard() }),
            .init(symbol: "chart.bar.fill", label: "NUMBERS", action: act { $0.numbers() }),
            .init(symbol: "play.circle", label: "REPLAY", action: act { $0.replay() }),
            .init(symbol: "square.grid.3x3", label: "GRID", on: m.gridOn, action: act { $0.grid() }),
            .init(symbol: m.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", label: "SOUND", on: m.soundOn,
                  action: act { $0.sound() }),
            .init(symbol: "flag.slash", label: "PICK UP", action: act { $0.pickUp() }),
            .init(symbol: "xmark.circle", label: "QUIT", action: act { $0.quit() })], k: k)
    }

    private func lastTiles(_ k: CGFloat) -> some View {
        let l = m.last
        let cells: [(String, String)] = [
            (l.map { String(format: "%.1f", $0.ballSpeedMps * 2.236936) } ?? "---", "BALL SPEED mph"),
            (l.map { PlayController.startLineText($0.startLineRad) } ?? "---", "START LINE"),
            (l.map { PlayController.distanceText($0.rolledM) } ?? "---", "ROLLED"),
            (l.map { $0.holed ? "In" : PlayController.lengthText($0.leaveM) } ?? "---", "LEAVE"),
            (l.map { Self.signedText($0.longM, "long", "short") } ?? "---", "LONG / SHORT"),
            (l.map { Self.signedText($0.leftM, "left", "right") } ?? "---", "LEFT / RIGHT"),
            (l.map { PlayController.distanceText($0.distanceM) } ?? "---", "PUTT LENGTH"),
            (l.map { String(format: "%.1f", $0.rollOutSpeedMps * 2.236936) } ?? "---", "ROLL SPEED mph")]
        return VStack(alignment: .leading, spacing: 6 * k) {
            Text("LAST PUTT").font(TVFont.make(15 * k, .heavy)).opacity(0.7).padding(.leading, 4 * k)
            // Plain rows, not LazyVGrid: a lazy grid takes the whole width and centers its columns,
            // which put these tiles in the middle of the TV over the flag (owner, build 45).
            VStack(alignment: .leading, spacing: 6 * k) {
                ForEach(0..<(cells.count / 2), id: \.self) { row in
                    HStack(spacing: 6 * k) {
                        tile(cells[2 * row].0, cells[2 * row].1, k)
                        tile(cells[2 * row + 1].0, cells[2 * row + 1].1, k)
                    }
                }
            }
            .fixedSize()
        }
    }

    static func signedText(_ v: Double, _ plus: String, _ minus: String) -> String {
        if abs(Units.inches(fromMeters: v)) < 0.5 { return "0 in" }
        return PlayController.lengthText(v) + " " + (v > 0 ? plus : minus)
    }

    private func tile(_ value: String, _ label: String, _ k: CGFloat, width: CGFloat? = nil) -> some View {
        VStack(spacing: 3 * k) {
            Text(value)
                .font(TVFont.make(27 * k, .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(label).font(TVFont.make(12 * k, .bold)).opacity(0.7)
        }
        .padding(.vertical, 10 * k)
        .padding(.horizontal, 6 * k)
        .frame(width: width ?? 150 * k)
        .background(Self.glass(10 * k))
    }

    private func scoreChip(_ k: CGFloat) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 2 * k) {
                Text(ScorecardView.toParText(m.toPar)).font(TVFont.make(34 * k, .heavy))
                Text("TO PAR").font(TVFont.make(12 * k, .bold)).opacity(0.7)
            }
            .frame(width: 110 * k)
            Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1.5 * k, height: 50 * k)
            VStack(spacing: 2 * k) {
                Text(m.played > 0 ? "\(m.played)" : "–").font(TVFont.make(34 * k, .heavy))
                Text("THRU").font(TVFont.make(12 * k, .bold)).opacity(0.7)
            }
            .frame(width: 110 * k)
        }
        .padding(.vertical, 10 * k)
        .background(Self.glass(12 * k))
        .tvTap(act { $0.scorecard() })
    }

    // MARK: Top right

    /// "Player 1 (+3)", "Player 1 (E)", and just the name before the first hole is done.
    static func badgeTitle(name: String, toPar: Int, played: Int) -> String {
        guard played > 0 else { return name }
        let par: String = toPar == 0 ? "E" : (toPar > 0 ? "+\(toPar)" : "\(toPar)")
        return name + " (" + par + ")"
    }

    private func holeBadge(_ k: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text("\(m.hole)")
                .font(TVFont.make(52 * k, .heavy))
                .foregroundColor(.black)
                .frame(width: 92 * k, height: 92 * k)
                .background(Color.white)
            VStack(alignment: .leading, spacing: 4 * k) {
                // Owner, Dec 16 2026: the name, then the score to par in parentheses.
                Text(Self.badgeTitle(name: m.playerName.isEmpty ? m.courseName : m.playerName, toPar: m.toPar,
                                     played: m.played))
                    .font(TVFont.make(28 * k, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text((m.playerName.isEmpty ? "" : m.courseName.uppercased() + " · ") + "PAR \(m.par) · "
                     + PlayController.distanceText(m.distanceM).uppercased())
                    .font(TVFont.make(19 * k, .semibold)).opacity(0.8)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 20 * k)
            .frame(width: 340 * k, height: 92 * k, alignment: .leading)
            .background(Color(red: 0.05, green: 0.10, blue: 0.20).opacity(0.92))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10 * k))
        .overlay(RoundedRectangle(cornerRadius: 10 * k).stroke(Color.white.opacity(0.2), lineWidth: 1.5 * k))
        .tvTap(act { $0.scorecard() })
    }

    private func nowTiles(_ k: CGFloat) -> some View {
        let inches: Double = Units.inches(fromMeters: m.riseM)
        let rise: String = abs(inches) < 0.5 ? "Level" : String(format: "%.0f in %@", abs(inches), inches > 0 ? "up" : "down")
        let aim: String = PlayController.aimText(m.aimOffsetM)
        let aimCap: String = aim.prefix(1).uppercased() + String(aim.dropFirst())
        let cells: [(String, String)] = [
            (PlayController.distanceText(m.distanceM), "DISTANCE"),
            (PlayController.distanceText(m.playsLikeM), "PLAYS LIKE"),
            (rise, "ELEVATION"),
            (aimCap, "AIM"),
            ("\(m.puttNumber)", "PUTT ON THIS HOLE")]
        return VStack(alignment: .trailing, spacing: 6 * k) {
            ForEach(cells.indices, id: \.self) { i in tile(cells[i].0, cells[i].1, k, width: 220 * k) }
        }
    }

    private func miniMap(_ k: CGFloat) -> some View {
        let side: CGFloat = 300 * k
        let up: Double = m.slope.upPercent, across: Double = m.slope.leftHighPercent
        let upText: String = String(format: "%.1f%% %@", abs(up), up >= 0 ? "UP" : "DOWN")
        let acrossText: String = abs(across) < 0.05 ? "0.0% FLAT" : String(format: "%.1f%% %@", abs(across), across > 0 ? "L→R" : "R→L")
        return VStack(spacing: 0) {
            HStack {
                Label("GREEN", systemImage: "scope").font(TVFont.make(15 * k, .bold))
                Spacer()
                ForEach([0.5, 1.5, 2.5, 3.5, 5.0], id: \.self) { p in
                    let c = SlopeMapImage.color(p)
                    RoundedRectangle(cornerRadius: 2 * k).fill(Color(red: c.0, green: c.1, blue: c.2))
                        .frame(width: 18 * k, height: 10 * k)
                }
                Text("SLOPE").font(TVFont.make(11 * k, .bold)).opacity(0.7)
            }
            .padding(.horizontal, 12 * k)
            .padding(.vertical, 8 * k)
            ZStack(alignment: .topLeading) {
                Color(red: 0.06, green: 0.16, blue: 0.08)
                if let img = m.mapImage {
                    Image(decorative: img, scale: 1).resizable().interpolation(.high)
                }
                mapOverlay(side, k)
            }
            .frame(width: side, height: side)
            HStack {
                Text(upText)
                Spacer()
                Text(acrossText)
            }
            .font(TVFont.make(17 * k, .bold))
            .monospacedDigit()
            .padding(.horizontal, 12 * k)
            .padding(.vertical, 8 * k)
        }
        .frame(width: side)
        .background(Self.glass(12 * k))
        .clipShape(RoundedRectangle(cornerRadius: 12 * k))
    }

    @ViewBuilder private func mapOverlay(_ side: CGFloat, _ k: CGFloat) -> some View {
        let f = { (p: CGPoint) -> CGPoint in CGPoint(x: p.x * side, y: p.y * side) }
        ForEach(m.mapPaths.indices, id: \.self) { i in
            Path { path in
                let pts: [CGPoint] = m.mapPaths[i].map(f)
                for (j, q) in pts.enumerated() {
                    if j == 0 { path.move(to: q) } else { path.addLine(to: q) }
                }
            }
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 2 * k, lineCap: .round, lineJoin: .round))
        }
        if let b = m.mapBall, let a = m.mapAim {
            Path { p in p.move(to: f(b)); p.addLine(to: f(a)) }
                .stroke(Self.lime.opacity(0.9), style: StrokeStyle(lineWidth: 2 * k, dash: [5 * k, 5 * k]))
        }
        if let c = m.mapCup {
            ZStack {
                Circle().fill(Color.black).frame(width: 10 * k, height: 10 * k)
                Circle().stroke(Self.lime, lineWidth: 2.5 * k).frame(width: 20 * k, height: 20 * k)
            }
            .position(f(c))
        }
        if let b = m.mapBall {
            Circle().fill(Color.white).frame(width: 12 * k, height: 12 * k)
                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1.5 * k))
                .position(f(b))
        }
    }

    // MARK: Center

    private func conditionsChip(_ k: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(String(format: "STIMP %g", m.stimpFt)).padding(.horizontal, 20 * k)
            Rectangle().fill(Color.white.opacity(0.2)).frame(width: 1.5 * k, height: 26 * k)
            Text(m.gimmeFt > 0 ? String(format: "GIMME %g FT", m.gimmeFt) : "NO GIMMES").padding(.horizontal, 20 * k)
        }
        .font(TVFont.make(20 * k, .bold))
        .padding(.vertical, 10 * k)
        .background(Capsule().fill(Color.black.opacity(0.6)))
    }

    private func banner(_ text: String, _ color: Color, _ k: CGFloat) -> some View {
        Text(text)
            .font(TVFont.make(52 * k, .heavy))
            .foregroundColor(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 30 * k)
            .padding(.vertical, 12 * k)
            .background(Self.glass(16 * k))
    }

    private func statusChip(_ k: CGFloat) -> some View {
        HStack(spacing: 12 * k) {
            Circle().fill(m.statusColor).frame(width: 18 * k, height: 18 * k)
            Text(m.status).font(TVFont.make(30 * k, .heavy))
        }
        .padding(.horizontal, 24 * k)
        .padding(.vertical, 10 * k)
        .background(Capsule().fill(Color.black.opacity(0.55)))
    }

    private func chevrons(_ k: CGFloat) -> some View {
        HStack(spacing: 22 * k) {
            Text("‹‹‹").tvTap(act { $0.aimLeft() })
            Circle().fill(Color.white).frame(width: 14 * k, height: 14 * k)
                .padding(10 * k)
                .tvTap(act { $0.aimReset() })
            Text("›››").tvTap(act { $0.aimRight() })
        }
        .font(TVFont.make(46 * k, .heavy))
        .padding(.horizontal, 26 * k)
        .background(Capsule().fill(Color.black.opacity(0.35)))
    }

    /// The distance card on top of the aim pole (over the flag until the aim moves), like GSPro's.
    @ViewBuilder private func pinMarker(_ size: CGSize, _ k: CGFloat) -> some View {
        if let p = m.pinPoint, p.x > 0.05, p.x < 0.95, p.y > 0.08, p.y < 0.98 {
            // p is the top of the aim pole: the card's pointer sits on it.
            let x: CGFloat = p.x * size.width
            let y: CGFloat = p.y * size.height - 58 * k
            let inches: Double = Units.inches(fromMeters: m.riseM)
            VStack(spacing: 0) {
                VStack(spacing: 2 * k) {
                    Text(PlayController.distanceText(m.distanceM))
                        .font(TVFont.make(34 * k, .heavy))
                    Rectangle().fill(Color.white.opacity(0.3)).frame(height: 1.5 * k)
                    HStack(spacing: 4 * k) {
                        Image(systemName: inches >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                            .foregroundColor(inches >= 0 ? Self.lime : Color(red: 1, green: 0.6, blue: 0.3))
                        Text(String(format: "%.0f in", abs(inches)))
                    }
                    .font(TVFont.make(18 * k, .bold))
                }
                .padding(.horizontal, 16 * k)
                .padding(.vertical, 8 * k)
                .background(RoundedRectangle(cornerRadius: 10 * k).fill(Color.black.opacity(0.72)))
                .overlay(RoundedRectangle(cornerRadius: 10 * k).stroke(Color.white.opacity(0.5), lineWidth: 1.5 * k))
                Triangle().fill(Color.black.opacity(0.72)).frame(width: 22 * k, height: 14 * k)
            }
            .fixedSize()
            .position(x: x, y: y)
        }
    }

    static func glass(_ r: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: r)
            .fill(LinearGradient(colors: [Color(red: 0.06, green: 0.09, blue: 0.08).opacity(0.84),
                                          Color(red: 0.02, green: 0.03, blue: 0.03).opacity(0.74)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: r).stroke(Color.white.opacity(0.14), lineWidth: 1.2))
    }
}

/// Pointer under the pin marker.
struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// The row of icon buttons top left on the TV (owner's in-play reference).
struct TVToolbar: View {
    struct Item {
        var symbol: String
        var label: String
        var on = false
        var action: (() -> Void)?
    }

    let items: [Item]
    let k: CGFloat

    var body: some View {
        HStack(spacing: 2 * k) {
            ForEach(items.indices, id: \.self) { i in
                VStack(spacing: 4 * k) {
                    Image(systemName: items[i].symbol).font(TVFont.make(22 * k, .semibold))
                    Text(items[i].label).font(TVFont.make(11 * k, .bold)).opacity(0.85)
                }
                .foregroundColor(items[i].on ? CourseSelectView.lime : .white)
                .frame(width: 74 * k, height: 58 * k)
                .tvTap(items[i].action)
            }
        }
        .padding(6 * k)
        .background(RoundHUD.glass(14 * k))
    }
}
