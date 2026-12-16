import PuttCore
import SwiftUI

/// Shot numbers screen: what the numbers screen shows, as plain values (snapshot renders it too).
struct NumbersModel {
    /// Oldest first; the last one is the putt being shown.
    var history: [ShotNumbers]
    var title: String
}

struct NumbersActions {
    var replay: () -> Void
    var scorecard: (() -> Void)?
    var close: () -> Void
}

/// After the owner's launch-monitor reference (Dec 16 2026): a row of headline tiles (last putt,
/// session average and ± spread), three diagrams, and buttons down the right. The replay replays
/// the last roll on the green at half speed (the camera clip of the stroke comes later).
struct NumbersView: View {
    let m: NumbersModel
    var actions: NumbersActions?

    static let lime = CourseSelectView.lime
    static let mph = 2.236936

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack {
                Color.black.opacity(0.45)
                HStack(alignment: .top, spacing: 22 * k) {
                    VStack(alignment: .leading, spacing: 20 * k) {
                        HStack {
                            Text(m.title.uppercased()).font(.system(size: 30 * k, weight: .heavy))
                            Spacer()
                            Text("\(m.history.count) putt" + (m.history.count == 1 ? "" : "s") + " · average ± spread")
                                .font(.system(size: 20 * k, weight: .semibold)).opacity(0.7)
                        }
                        tiles(k)
                        HStack(spacing: 18 * k) {
                            panel("START LINE", k) { startLineDiagram(k) }
                            panel("SPEED: SHORT / LONG", k) { speedDiagram(k) }
                            panel("WHERE THEY FINISHED", k) { scatterDiagram(k) }
                        }
                    }
                    buttons(k)
                }
                .padding(34 * k)
                .background(RoundHUD.glass(22 * k))
                .frame(maxWidth: 1780 * k)
                .tvClickArea()
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var last: ShotNumbers? { m.history.last }

    // MARK: Tiles

    private func tiles(_ k: CGFloat) -> some View {
        let h = m.history
        let speed = MeanSpread(h.map { $0.ballSpeedMps * Self.mph })
        let line = MeanSpread(h.map { Units.degrees(fromRadians: $0.startLineRad) })
        let long = MeanSpread(h.map { Units.feet(fromMeters: $0.longM) })
        let leave = MeanSpread(h.map { Units.feet(fromMeters: $0.leaveM) })
        let roll = MeanSpread(h.map { $0.rollOutSpeedMps * Self.mph })
        let made: Int = h.filter(\.holed).count
        return HStack(spacing: 12 * k) {
            tile("BALL SPEED", last.map { String(format: "%.1f", $0.ballSpeedMps * Self.mph) }, "mph", speed, "%.1f", k)
            tile("START LINE", last.map { PlayController.startLineText($0.startLineRad) }, "", line, "%.1f°", k)
            tile("LONG / SHORT", last.map { RoundHUD.signedText($0.longM, "long", "short") }, "", long, "%.1f ft", k)
            tile("LEAVE", last.map { $0.holed ? "Holed" : PlayController.lengthText($0.leaveM) }, "", leave, "%.1f ft", k)
            tile("ROLL SPEED", last.map { String(format: "%.1f", $0.rollOutSpeedMps * Self.mph) }, "mph", roll, "%.1f", k)
            tile("MADE", "\(made)/\(h.count)", "", nil, "", k)
        }
    }

    private func tile(_ label: String, _ value: String?, _ unit: String, _ s: MeanSpread?, _ fmt: String,
                      _ k: CGFloat) -> some View {
        VStack(spacing: 6 * k) {
            Text(label).font(.system(size: 17 * k, weight: .heavy)).opacity(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 6 * k) {
                Text(value ?? "---").font(.system(size: 44 * k, weight: .heavy, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                if !unit.isEmpty { Text(unit).font(.system(size: 18 * k, weight: .bold)).opacity(0.7) }
            }
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1.5 * k)
            HStack {
                Text(s.map { String(format: "AVG " + fmt, $0.mean) } ?? " ")
                Spacer()
                Text(s.map { String(format: "± " + fmt, $0.spread) } ?? " ")
            }
            .font(.system(size: 16 * k, weight: .bold))
            .monospacedDigit()
            .opacity(0.8)
        }
        .padding(16 * k)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.white.opacity(0.07)))
    }

    // MARK: Diagrams

    private func panel<Content: View>(_ title: String, _ k: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10 * k) {
            Text(title).font(.system(size: 17 * k, weight: .heavy)).opacity(0.75)
            content().frame(maxWidth: .infinity).frame(height: 440 * k)
        }
        .padding(16 * k)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.white.opacity(0.07)))
    }

    /// Start lines fanned out from the ball, 1° per 22 px each side of the aim line, the last in lime.
    private func startLineDiagram(_ k: CGFloat) -> some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width, h: CGFloat = g.size.height
            let ball = CGPoint(x: w / 2, y: h - 20 * k)
            let len: CGFloat = h - 60 * k
            ZStack {
                Path { p in p.move(to: ball); p.addLine(to: CGPoint(x: w / 2, y: ball.y - len)) }
                    .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 2 * k, dash: [6 * k, 6 * k]))
                ForEach(m.history.indices, id: \.self) { i in
                    let deg: Double = Units.degrees(fromRadians: m.history[i].startLineRad)
                    // Exaggerated ×6 so a degree shows; left is left.
                    let a: Double = max(-40, min(40, deg * 6)) * Double.pi / 180
                    let end = CGPoint(x: ball.x - CGFloat(sin(a)) * len, y: ball.y - CGFloat(cos(a)) * len)
                    let isLast: Bool = i == m.history.count - 1
                    Path { p in p.move(to: ball); p.addLine(to: end) }
                        .stroke(isLast ? Self.lime : Color.white.opacity(0.35), lineWidth: (isLast ? 4 : 2) * k)
                }
                Circle().fill(Color.white).frame(width: 16 * k, height: 16 * k).position(ball)
                VStack {
                    HStack {
                        Text("LEFT"); Spacer(); Text("RIGHT")
                    }
                    .font(.system(size: 14 * k, weight: .bold)).opacity(0.6)
                    Spacer()
                }
            }
        }
    }

    /// Long (+) or short (−) of the cup for every putt, ±3 ft zone shaded, the last in lime.
    private func speedDiagram(_ k: CGFloat) -> some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width, h: CGFloat = g.size.height
            let scale: CGFloat = (h / 2 - 20 * k) / 6  // px per ft, ±6 ft
            let mid: CGFloat = h / 2
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Self.lime.opacity(0.12)).frame(width: w, height: 6 * scale).position(x: w / 2, y: mid)
                Path { p in p.move(to: CGPoint(x: 0, y: mid)); p.addLine(to: CGPoint(x: w, y: mid)) }
                    .stroke(Color.white.opacity(0.6), lineWidth: 2 * k)
                Text("LONG").font(.system(size: 14 * k, weight: .bold)).opacity(0.6).position(x: 30 * k, y: 12 * k)
                Text("SHORT").font(.system(size: 14 * k, weight: .bold)).opacity(0.6).position(x: 34 * k, y: h - 12 * k)
                Text("HOLE").font(.system(size: 14 * k, weight: .bold)).opacity(0.8).position(x: w - 30 * k, y: mid - 14 * k)
                ForEach(m.history.indices, id: \.self) { i in
                    let ft: Double = max(-6, min(6, Units.feet(fromMeters: m.history[i].longM)))
                    let n: Int = max(1, m.history.count)
                    let x: CGFloat = 70 * k + (w - 120 * k) * CGFloat(i + 1) / CGFloat(n + 1)
                    let isLast: Bool = i == m.history.count - 1
                    Circle().fill(isLast ? Self.lime : Color.white.opacity(0.75))
                        .frame(width: (isLast ? 20 : 13) * k, height: (isLast ? 20 : 13) * k)
                        .position(x: x, y: mid - CGFloat(ft) * scale)
                }
            }
        }
    }

    /// Where every putt finished around the cup (left/right, long/short), rings at 1.5 and 3 ft.
    private func scatterDiagram(_ k: CGFloat) -> some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width, h: CGFloat = g.size.height
            let c = CGPoint(x: w / 2, y: h / 2)
            let scale: CGFloat = (min(w, h) / 2 - 16 * k) / 6  // px per ft, 6 ft radius
            ZStack(alignment: .topLeading) {
                ForEach([1.5, 3.0, 6.0], id: \.self) { r in
                    Circle().stroke(Color.white.opacity(r == 3 ? 0.45 : 0.2), lineWidth: 1.5 * k)
                        .frame(width: CGFloat(2 * r) * scale, height: CGFloat(2 * r) * scale)
                        .position(c)
                }
                Circle().fill(Color.black).frame(width: 14 * k, height: 14 * k).position(c)
                ForEach(m.history.indices, id: \.self) { i in
                    let s = m.history[i]
                    let x: Double = max(-6, min(6, -Units.feet(fromMeters: s.leftM)))
                    let y: Double = max(-6, min(6, Units.feet(fromMeters: s.longM)))
                    let isLast: Bool = i == m.history.count - 1
                    Circle().fill(isLast ? Self.lime : Color.white.opacity(0.75))
                        .frame(width: (isLast ? 18 : 12) * k, height: (isLast ? 18 : 12) * k)
                        .position(x: c.x + CGFloat(x) * scale, y: c.y - CGFloat(y) * scale)
                }
                Text("3 ft").font(.system(size: 13 * k, weight: .bold)).opacity(0.6)
                    .position(x: c.x + 3 * scale + 18 * k, y: c.y)
            }
        }
    }

    // MARK: Buttons

    private func buttons(_ k: CGFloat) -> some View {
        VStack(spacing: 14 * k) {
            button("Replay", "play.fill", primary: false, k).tvTap(actions?.replay)
            if let a = actions?.scorecard {
                button("Scorecard", "list.number", primary: false, k).tvTap(a)
            }
            Spacer()
            button("Continue", "return", primary: true, k).tvTap(actions?.close)
        }
        .frame(width: 230 * k)
    }

    private func button(_ title: String, _ symbol: String, primary: Bool, _ k: CGFloat) -> some View {
        HStack(spacing: 10 * k) {
            Image(systemName: symbol).font(.system(size: 22 * k, weight: .bold))
            Text(title).font(.system(size: 24 * k, weight: .bold))
            Spacer(minLength: 0)
        }
        .foregroundColor(primary ? .black : .white)
        .padding(.horizontal, 22 * k)
        .frame(height: 70 * k)
        .background(RoundedRectangle(cornerRadius: 14 * k).fill(primary ? Self.lime : Color.white.opacity(0.1)))
    }
}
