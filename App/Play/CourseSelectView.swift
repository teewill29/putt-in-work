import PuttCore
import SwiftUI

/// Everything the course-select screen shows, as plain values (the CI snapshot renders it too).
struct CourseSelectModel {
    var courseNames: [String]
    var courseIndex: Int
    var name: String
    var holeCount: Int
    var parTotal: Int?
    var stimpFt: Double
    var gimmeFt: Double
    /// 1-based hole being previewed.
    var hole: Int
    var par: Int?
    var distanceM: Double?
    var riseM: Double?
    var playsLikeM: Double?
    var longestM: Double?
    var tip: String
    /// Ball and cup on screen, fractions of the view (0,0 top left).
    var ballPoint: CGPoint?
    var cupPoint: CGPoint?
    var loading: Bool
    /// Who's playing, seats 1–4 (nil = empty seat). Build 84.
    var players: [String?] = ["Player 1", nil, nil, nil]

    /// Builds the model for a saved course and one of its holes.
    @MainActor static func make(course: Course?, names: [String], index: Int, hole: Int, stimpFt: Double, gimmeFt: Double,
                     ballPoint: CGPoint?, cupPoint: CGPoint?, loading: Bool) -> CourseSelectModel {
        let name: String = index < names.count ? names[index] : "Random course"
        var m = CourseSelectModel(courseNames: names, courseIndex: index, name: name, holeCount: 18, parTotal: nil,
                                  stimpFt: stimpFt, gimmeFt: gimmeFt, hole: hole + 1, par: nil, distanceM: nil, riseM: nil,
                                  playsLikeM: nil, longestM: nil, tip: "", ballPoint: ballPoint, cupPoint: cupPoint,
                                  loading: loading)
        guard let c = course, !c.holes.isEmpty else {
            m.tip = index >= names.count ? "A new set of 18 greens, built when you start. Different every time."
                                         : "Loading the course…"
            return m
        }
        m.holeCount = c.holes.count
        m.parTotal = c.holes.reduce(0) { $0 + $1.par }
        var hardest = (hole: 0, effectM: -1.0, distanceM: 0.0, riseM: 0.0, playsM: 0.0)
        var longest = 0.0
        for (i, h) in c.holes.enumerated() {
            let g = c.green(for: h)
            let cup = g.cups[h.cupIndex]
            let d: Double = (cup - h.start).length
            let rise: Double = g.rise(from: h.start, to: cup)
            let plays: Double = FeelDistance.playsLikeM(pathM: d, riseM: rise, stimpFt: stimpFt)
            longest = max(longest, d)
            if i == hole {
                m.par = h.par
                m.distanceM = d
                m.riseM = rise
                m.playsLikeM = plays
            }
            let effect: Double = abs(plays - d)
            if effect > hardest.effectM { hardest = (i + 1, effect, d, rise, plays) }
        }
        m.longestM = longest
        let riseIn: Double = Units.inches(fromMeters: abs(hardest.riseM))
        let way: String = hardest.riseM >= 0 ? "uphill" : "downhill"
        m.tip = "Hole \(hardest.hole) has the biggest slope to read: " + PlayController.distanceText(hardest.distanceM)
            + String(format: ", %.0f in %@, plays like ", riseIn, way) + PlayController.distanceText(hardest.playsM) + "."
        return m
    }
}

struct CourseSelectActions {
    var pickCourse: (Int) -> Void
    var hole: (_ left: Bool) -> Void
    var start: () -> Void
    var menu: () -> Void
    /// Green speed for the round, ± feet on the stimpmeter.
    var stimp: (Double) -> Void
    /// A seat clicked: its next player.
    var seat: (Int) -> Void = { _ in }
}

/// Course select on the TV, after the owner's reference: aerial of the hole, dark glass cards
/// with a lime accent, pin and ball marked with the distance, a hole capsule at the bottom.
struct CourseSelectView: View {
    let model: CourseSelectModel
    var actions: CourseSelectActions?

    private func act(_ f: @escaping (CourseSelectActions) -> Void) -> (() -> Void)? {
        guard let a = actions else { return nil }
        return { f(a) }
    }
    static let lime = Color(red: 0.78, green: 0.95, blue: 0.22)

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack(alignment: .topLeading) {
                // Shade the left so the cards read over the turf.
                LinearGradient(colors: [Color.black.opacity(0.55), Color.black.opacity(0)], startPoint: .leading,
                               endPoint: UnitPoint(x: 0.45, y: 0.5))
                markers(geo.size, k)
                VStack(alignment: .leading, spacing: 22 * k) {
                    header(k)
                    conditions(k)
                    tipCard(k)
                    Spacer()
                }
                .frame(width: 560 * k, alignment: .leading)
                .padding(.leading, 48 * k)
                .padding(.top, 44 * k)
                // Who's playing (build 84): bottom right, above Start round.
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        playersCard(k).frame(width: 560 * k)
                    }
                    .padding(.trailing, 48 * k)
                    .padding(.bottom, 170 * k)
                }
                VStack {
                    Spacer()
                    HStack(alignment: .center) {
                        coursePicker(k)
                        Spacer()
                        startButton(k)
                    }
                    .overlay(holeCapsule(k))
                    .padding(.horizontal, 48 * k)
                    .padding(.bottom, 40 * k)
                }
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: Left column

    private func header(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            HStack(spacing: 10 * k) {
                chip("‹ Menu", fill: Color.white.opacity(0.14), text: .white, k).tvTap(act { $0.menu() })
                chip("Course select", fill: Self.lime, text: .black, k)
                chip(model.loading ? "LOADING" : "\(model.holeCount) HOLES", fill: Color.white.opacity(0.14), text: .white, k)
            }
            Text(model.name)
                .font(TVFont.make(86 * k, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            HStack(spacing: 22 * k) {
                Label(model.parTotal.map { "Par \($0)" } ?? "Par —", systemImage: "flag")
                Label(String(format: "Stimp %g", model.stimpFt), systemImage: "speedometer")
            }
            .font(TVFont.make(26 * k, .medium))
            .opacity(0.85)
        }
    }

    private func conditions(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16 * k) {
            Label("Green conditions", systemImage: "leaf.fill")
                .font(TVFont.make(28 * k, .semibold))
            chip(model.gimmeFt > 0 ? String(format: "Gimme inside %g ft", model.gimmeFt) : "No gimmes",
                 fill: Self.lime.opacity(0.18), text: Self.lime, k)
            HStack(alignment: .center, spacing: 14 * k) {
                roundButton("minus", k).tvTap(act { $0.stimp(-0.5) })
                Text(String(format: "%g", model.stimpFt)).font(TVFont.make(72 * k, .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 110 * k)
                roundButton("plus", k).tvTap(act { $0.stimp(0.5) })
                Text("on the stimpmeter").font(TVFont.make(26 * k, .medium)).opacity(0.8)
            }
            HStack(spacing: 14 * k) {
                miniCard(model.longestM.map(PlayController.distanceText) ?? "—", "Longest first putt", k)
                miniCard(model.parTotal.map { "\($0)" } ?? "—", "Par for 18", k)
            }
        }
        .padding(26 * k)
        .background(glass(22 * k))
    }

    private func playersCard(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            HStack {
                Label("Players", systemImage: "person.2.fill").font(TVFont.make(28 * k, .semibold))
                Spacer()
                Text("Click a seat, or 1–4").font(TVFont.make(18 * k, .medium)).opacity(0.7)
            }
            HStack(spacing: 10 * k) {
                ForEach(0..<model.players.count, id: \.self) { i in
                    let name: String? = model.players[i]
                    VStack(spacing: 2 * k) {
                        Text("\(i + 1)").font(TVFont.make(15 * k, .heavy)).opacity(0.6)
                        Text(name ?? "+ Add")
                            .font(TVFont.make(26 * k, name == nil ? .medium : .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .foregroundColor(name == nil ? .white.opacity(0.6) : (i == 0 ? .black : .white))
                    .padding(.vertical, 10 * k)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 14 * k)
                        .fill(name == nil ? Color.white.opacity(0.06) : (i == 0 ? Self.lime : Color.white.opacity(0.18))))
                    .overlay(RoundedRectangle(cornerRadius: 14 * k)
                        .stroke(Color.white.opacity(name == nil ? 0.18 : 0), style: StrokeStyle(lineWidth: 1.5 * k, dash: [6 * k, 5 * k])))
                    .tvTap(act { $0.seat(i) })
                }
            }
        }
        .padding(.horizontal, 26 * k)
        .padding(.vertical, 20 * k)
        .background(glass(22 * k))
    }

    private func tipCard(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            Label("Read tip", systemImage: "sparkles")
                .font(TVFont.make(28 * k, .semibold))
            Text(model.tip)
                .font(TVFont.make(26 * k, .regular))
                .fixedSize(horizontal: false, vertical: true)
                .opacity(0.92)
        }
        .padding(26 * k)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack(alignment: .bottom) {
                glass(22 * k)
                // Lime glow along the bottom, like the reference's tip card.
                RadialGradient(colors: [Self.lime.opacity(0.45), Self.lime.opacity(0)], center: .bottom,
                               startRadius: 0, endRadius: 220 * k)
                    .frame(height: 120 * k)
                    .clipShape(RoundedRectangle(cornerRadius: 22 * k))
            }
        )
    }

    // MARK: Markers on the green

    @ViewBuilder private func markers(_ size: CGSize, _ k: CGFloat) -> some View {
        if let b = model.ballPoint, let c = model.cupPoint {
            let bp = CGPoint(x: b.x * size.width, y: b.y * size.height)
            let cp = CGPoint(x: c.x * size.width, y: c.y * size.height)
            ZStack(alignment: .topLeading) {
                Path { p in p.move(to: bp); p.addLine(to: cp) }
                    .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 3 * k, lineCap: .round, dash: [2 * k, 12 * k]))
                if let d = model.distanceM {
                    chip(PlayController.distanceText(d), fill: Color.white, text: .black, k)
                        .position(x: (bp.x + cp.x) / 2, y: (bp.y + cp.y) / 2)
                }
                Circle().fill(Color.white).frame(width: 18 * k, height: 18 * k)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 2 * k))
                    .position(bp)
                ZStack {
                    Circle().fill(Self.lime.opacity(0.25)).frame(width: 64 * k, height: 64 * k)
                    Circle().stroke(Self.lime, lineWidth: 4 * k).frame(width: 40 * k, height: 40 * k)
                    Circle().fill(Self.lime).frame(width: 14 * k, height: 14 * k)
                }
                .position(cp)
                callout(k)
                    .position(x: min(size.width - 260 * k, cp.x + 250 * k), y: max(80 * k, cp.y - 10 * k))
            }
        }
    }

    private func callout(_ k: CGFloat) -> some View {
        HStack(spacing: 16 * k) {
            VStack(spacing: 0) {
                Text("Par").font(TVFont.make(18 * k, .medium))
                Text(model.par.map { "\($0)" } ?? "—").font(TVFont.make(40 * k, .bold))
            }
            .foregroundColor(.black)
            .frame(width: 70 * k, height: 78 * k)
            .background(RoundedRectangle(cornerRadius: 14 * k).fill(Self.lime))
            VStack(alignment: .leading, spacing: 6 * k) {
                row("Distance to hole", model.distanceM.map(PlayController.distanceText) ?? "—", k)
                row("Elevation", riseText, k)
                row("Plays like", model.playsLikeM.map(PlayController.distanceText) ?? "—", k)
            }
        }
        .padding(12 * k)
        .background(glass(20 * k))
    }

    private var riseText: String {
        guard let r = model.riseM else { return "—" }
        let inches: Double = Units.inches(fromMeters: r)
        if abs(inches) < 0.5 { return "level" }
        return String(format: "%+.0f in", inches)
    }

    private func row(_ label: String, _ value: String, _ k: CGFloat) -> some View {
        HStack(spacing: 18 * k) {
            Text(label).font(TVFont.make(24 * k, .medium)).opacity(0.8)
            Spacer(minLength: 0)
            Text(value).font(TVFont.make(28 * k, .semibold)).monospacedDigit()
        }
        .frame(width: 380 * k)
    }

    // MARK: Bottom bar

    private func holeCapsule(_ k: CGFloat) -> some View {
        HStack(spacing: 14 * k) {
            roundButton("chevron.left", k).tvTap(act { $0.hole(true) })
            HStack(spacing: 26 * k) {
                capsuleStat(model.par.map { "\($0)" } ?? "—", "Par", k)
                VStack(spacing: 0) {
                    Text("\(model.hole)").font(TVFont.make(46 * k, .semibold)).monospacedDigit()
                    Text("Hole").font(TVFont.make(18 * k, .medium)).opacity(0.7)
                }
                .frame(width: 104 * k, height: 104 * k)
                .background(Circle().fill(Color.black.opacity(0.55)))
                .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1.5 * k))
                capsuleStat(model.distanceM.map(PlayController.distanceText) ?? "—", "Putt", k)
            }
            .padding(.horizontal, 26 * k)
            .padding(.vertical, 6 * k)
            .background(Capsule().fill(Color.black.opacity(0.45)))
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
            roundButton("chevron.right", k).tvTap(act { $0.hole(false) })
        }
    }

    private func capsuleStat(_ value: String, _ label: String, _ k: CGFloat) -> some View {
        VStack(spacing: 2 * k) {
            Text(value).font(TVFont.make(30 * k, .semibold)).monospacedDigit()
            Text(label).font(TVFont.make(18 * k, .medium)).opacity(0.7)
        }
        .frame(minWidth: 80 * k)
    }

    private func roundButton(_ symbol: String, _ k: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(TVFont.make(24 * k, .semibold))
            .frame(width: 64 * k, height: 64 * k)
            .background(Circle().fill(Color.black.opacity(0.45)))
            .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
    }

    private func coursePicker(_ k: CGFloat) -> some View {
        HStack(spacing: 4 * k) {
            ForEach(0...model.courseNames.count, id: \.self) { i in
                let selected: Bool = i == model.courseIndex
                Text(i < model.courseNames.count ? model.courseNames[i] : "Random")
                    .font(TVFont.make(22 * k, selected ? .semibold : .medium))
                    .foregroundColor(selected ? .black : .white.opacity(0.75))
                    .padding(.horizontal, 20 * k)
                    .padding(.vertical, 12 * k)
                    .background(Capsule().fill(selected ? Self.lime : Color.clear))
                    .tvTap(act { $0.pickCourse(i) })
            }
        }
        .padding(6 * k)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
    }

    private func startButton(_ k: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 8 * k) {
            Text("Click, or ←/→ hole · ↑/↓ course").font(TVFont.make(18 * k, .medium)).opacity(0.7)
            HStack(spacing: 12 * k) {
                Text("Start round").font(TVFont.make(26 * k, .semibold))
                Image(systemName: "return").font(TVFont.make(22 * k, .bold))
            }
            .foregroundColor(.black)
            .padding(.horizontal, 30 * k)
            .padding(.vertical, 18 * k)
            .background(Capsule().fill(Self.lime))
            .tvTap(act { $0.start() })
        }
    }

    // MARK: Pieces

    private func chip(_ text: String, fill: Color, text color: Color, _ k: CGFloat) -> some View {
        Text(text)
            .font(TVFont.make(20 * k, .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 14 * k)
            .padding(.vertical, 7 * k)
            .background(Capsule().fill(fill))
    }

    private func miniCard(_ value: String, _ label: String, _ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4 * k) {
            Text(value).font(TVFont.make(34 * k, .semibold)).monospacedDigit()
            Text(label).font(TVFont.make(18 * k, .medium)).opacity(0.75)
        }
        .padding(16 * k)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16 * k).fill(Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 16 * k).stroke(Color.white.opacity(0.12), lineWidth: 1 * k))
    }

    private func glass(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.09).opacity(0.82),
                                          Color(red: 0.02, green: 0.04, blue: 0.03).opacity(0.70)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.white.opacity(0.14), lineWidth: 1.5))
    }
}
