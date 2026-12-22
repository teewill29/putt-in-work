import PuttCore
import SwiftUI

/// The TV's Stats screen: players down the left, then the highlighted player's progress (rounds,
/// scoring, trend) or putting breakdown by distance (owner, Dec 16 2026: "average start line,
/// average leave on 10 feet, 15 feet, 20 feet…"). ↑/↓ player · S tab · ←/→ filter · Return play as.
struct ProfileView: View {
    let m: ProfileScreenModel
    var actions: ProfileActions?

    private static let lime = CourseSelectView.lime
    private static let ink = Color(red: 0.04, green: 0.06, blue: 0.10)

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.78)
                VStack(alignment: .leading, spacing: 0) {
                    topBar(k)
                    HStack(alignment: .top, spacing: 30 * k) {
                        playerList(k)
                        VStack(alignment: .leading, spacing: 18 * k) {
                            if m.history == nil {
                                Text("Loading…").font(TVFont.make(34 * k, .semibold)).opacity(0.7)
                            } else if m.putting, let s = m.stats {
                                puttingTab(s, k)
                            } else if let h = m.history {
                                progressTab(h, k)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .padding(.horizontal, 40 * k)
                    .padding(.top, 24 * k)
                    Text("↑/↓ player · S = Progress / Putting · ←/→ filter · Return = play as · N = new player · E = rename · P = next putter · C = putter check · X = export CSV · Esc = menu")
                        .font(TVFont.make(20 * k, .medium))
                        .opacity(0.6)
                        .padding(.horizontal, 40 * k)
                        .padding(.vertical, 20 * k)
                }
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func act(_ f: @escaping (ProfileActions) -> Void) -> (() -> Void)? {
        guard let a = actions else { return nil }
        return { f(a) }
    }

    // MARK: Top bar

    private func topBar(_ k: CGFloat) -> some View {
        HStack(spacing: 18 * k) {
            Label("Menu", systemImage: "chevron.left")
                .font(TVFont.make(22 * k, .semibold))
                .padding(.horizontal, 22 * k)
                .padding(.vertical, 12 * k)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .tvTap(act { $0.back() })
            Text("STATS").font(TVFont.make(44 * k, .heavy)).tracking(3 * k)
            Spacer()
            HStack(spacing: 6 * k) {
                tab("Progress", "chart.line.uptrend.xyaxis", selected: !m.putting, k).tvTap(act { $0.tab(false) })
                tab("Putting", "scope", selected: m.putting, k).tvTap(act { $0.tab(true) })
            }
            .padding(5 * k)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            Spacer()
            Label(m.filterLabel, systemImage: "line.3.horizontal.decrease.circle")
                .font(TVFont.make(22 * k, .semibold))
                .padding(.horizontal, 22 * k)
                .padding(.vertical, 12 * k)
                .background(Capsule().fill(Color.white.opacity(m.putting ? 0.14 : 0.06)))
                .opacity(m.putting ? 1 : 0.5)
                .tvTap(act { $0.filter() })
            Label("Export CSV", systemImage: "square.and.arrow.up")
                .font(TVFont.make(22 * k, .semibold))
                .padding(.horizontal, 22 * k)
                .padding(.vertical, 12 * k)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .tvTap(act { $0.export() })
        }
        .padding(.horizontal, 40 * k)
        .padding(.top, 30 * k)
    }

    private func tab(_ title: String, _ symbol: String, selected: Bool, _ k: CGFloat) -> some View {
        Label(title, systemImage: symbol)
            .font(TVFont.make(24 * k, .bold))
            .foregroundColor(selected ? .black : .white.opacity(0.8))
            .padding(.horizontal, 26 * k)
            .padding(.vertical, 10 * k)
            .background(Capsule().fill(selected ? Self.lime : Color.clear))
    }

    // MARK: Players

    private func playerList(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            Text("PLAYERS").font(TVFont.make(18 * k, .bold)).opacity(0.6)
            ForEach(m.players.indices, id: \.self) { i in
                let p = m.players[i]
                let on = i == m.highlighted
                HStack(spacing: 14 * k) {
                    ZStack {
                        Circle().fill(on ? Self.lime : Color.white.opacity(0.15))
                        Text(String(p.name.prefix(1)).uppercased())
                            .font(TVFont.make(26 * k, .heavy))
                            .foregroundColor(on ? .black : .white)
                    }
                    .frame(width: 52 * k, height: 52 * k)
                    VStack(alignment: .leading, spacing: 2 * k) {
                        Text(p.name).font(TVFont.make(28 * k, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                        if m.putterNames.indices.contains(i) {
                            Text(m.putterNames[i]).font(TVFont.make(16 * k, .semibold)).opacity(0.7).lineLimit(1)
                        }
                        if p.id == m.currentID {
                            Text("PLAYING").font(TVFont.make(14 * k, .heavy)).foregroundColor(Self.lime)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16 * k)
                .padding(.vertical, 12 * k)
                .background(RoundedRectangle(cornerRadius: 12 * k).fill(Color.white.opacity(on ? 0.12 : 0.04)))
                .overlay(RoundedRectangle(cornerRadius: 12 * k)
                    .stroke(on ? Self.lime : Color.white.opacity(0.1), lineWidth: (on ? 3 : 1) * k))
                .tvTap(act { a in on ? a.playAs(i) : a.highlight(i) })
            }
            Label("Add player", systemImage: "plus")
                .font(TVFont.make(24 * k, .semibold))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14 * k)
                .background(RoundedRectangle(cornerRadius: 12 * k).fill(Self.lime))
                .tvTap(act { $0.add() })
                .padding(.top, 6 * k)
            HStack(spacing: 10 * k) {
                smallButton("Rename", "pencil", k).tvTap(act { a in a.rename(m.highlighted) })
                smallButton("Remove", "trash", k).tvTap(act { a in a.remove(m.highlighted) })
            }
            putterPanel(k)
        }
        .frame(width: 330 * k, alignment: .topLeading)
    }

    /// The highlighted player's putter (build 82): P = next putter, C = putter check.
    private func putterPanel(_ k: CGFloat) -> some View {
        let name = m.putterNames.indices.contains(m.highlighted) ? m.putterNames[m.highlighted] : "–"
        return VStack(alignment: .leading, spacing: 10 * k) {
            Text("PUTTER").font(TVFont.make(18 * k, .bold)).opacity(0.6).padding(.top, 18 * k)
            HStack(spacing: 10 * k) {
                Image(systemName: "arrow.triangle.2.circlepath")
                Text(name).font(TVFont.make(24 * k, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16 * k).padding(.vertical, 12 * k)
            .background(RoundedRectangle(cornerRadius: 12 * k).fill(Color.white.opacity(0.1)))
            .tvTap(act { a in a.cyclePutter(m.highlighted) })
            HStack(spacing: 10 * k) {
                smallButton("Add", "plus", k).tvTap(act { a in a.addPutter(m.highlighted) })
                smallButton("Rename", "pencil", k).tvTap(act { a in a.renamePutter(m.highlighted) })
            }
            Label("Putter check", systemImage: "ruler")
                .font(TVFont.make(22 * k, .semibold))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12 * k)
                .background(RoundedRectangle(cornerRadius: 12 * k).fill(Self.lime))
                .tvTap(act { a in a.checkPutter(m.highlighted) })
            Text(m.putterNote).font(TVFont.make(15 * k, .medium)).opacity(0.55).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func smallButton(_ title: String, _ symbol: String, _ k: CGFloat) -> some View {
        Label(title, systemImage: symbol)
            .font(TVFont.make(20 * k, .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12 * k)
            .background(RoundedRectangle(cornerRadius: 12 * k).fill(Color.white.opacity(0.1)))
    }

    // MARK: Progress

    private func progressTab(_ h: PlayerHistory, _ k: CGFloat) -> some View {
        let all = h.finished
        let recent = h.recent
        return VStack(alignment: .leading, spacing: 22 * k) {
            HStack(spacing: 14 * k) {
                tile("\(h.roundsFinished)", "ROUNDS", sub: "\(h.holesPlayed) holes", k)
                tile(Self.toPar(h.averageToPar(recent)), "AVG TO PAR", sub: "last \(recent.count) · all " + Self.toPar(h.averageToPar(all)), k)
                tile(Self.num(h.puttsPerHole(recent), "%.2f"), "PUTTS / HOLE", sub: "all " + Self.num(h.puttsPerHole(all), "%.2f"), k)
                tile(Self.pct(h.onePuttRate(recent)), "1-PUTTS", sub: "all " + Self.pct(h.onePuttRate(all)), k)
                tile(Self.pct(h.threePuttRate(recent)), "3-PUTTS", sub: "all " + Self.pct(h.threePuttRate(all)), k)
                tile(Self.num(h.strokesGainedPer18(recent), "%+.1f"), "SG / 18", sub: "vs tour · all " + Self.num(h.strokesGainedPer18(all), "%+.1f"), k)
            }
            HStack(alignment: .top, spacing: 22 * k) {
                trendChart(h.trend(last: 12), k)
                VStack(alignment: .leading, spacing: 18 * k) {
                    bestCourses(h, k)
                    makeBands(h.bands(all), k)
                }
                .frame(width: 520 * k, alignment: .topLeading)
            }
        }
    }

    private func tile(_ value: String, _ label: String, sub: String, _ k: CGFloat) -> some View {
        VStack(spacing: 4 * k) {
            Text(value).font(TVFont.make(46 * k, .heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(TVFont.make(15 * k, .bold)).opacity(0.75)
            Text(sub).font(TVFont.make(14 * k, .medium)).opacity(0.55).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.vertical, 14 * k)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12 * k).fill(Color.white.opacity(0.07)))
    }

    /// Score to par of the last finished rounds, oldest left: bars up = over par.
    private func trendChart(_ rounds: [RoundRecord], _ k: CGFloat) -> some View {
        let maxAbs = max(3, rounds.map { abs($0.toPar) }.max() ?? 3)
        let h: CGFloat = 300 * k
        let df = DateFormatter()
        df.dateFormat = "M/d"
        return VStack(alignment: .leading, spacing: 10 * k) {
            Text("LAST \(rounds.count) ROUNDS · TO PAR").font(TVFont.make(18 * k, .bold)).opacity(0.6)
            if rounds.isEmpty {
                Text("Finish a round to start the trend.").font(TVFont.make(24 * k, .medium)).opacity(0.6)
                    .frame(height: h)
            } else {
                HStack(alignment: .center, spacing: 10 * k) {
                    ForEach(rounds.indices, id: \.self) { i in
                        let r = rounds[i]
                        let frac = CGFloat(abs(r.toPar)) / CGFloat(maxAbs)
                        let bar = max(4 * k, frac * h / 2)
                        let color: Color = r.toPar > 0 ? .orange : (r.toPar < 0 ? Self.lime : .white)
                        VStack(spacing: 4 * k) {
                            ZStack {
                                Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1.5 * k)
                                RoundedRectangle(cornerRadius: 4 * k)
                                    .fill(color)
                                    .frame(width: 34 * k, height: bar)
                                    .offset(y: r.toPar > 0 ? -bar / 2 : (r.toPar < 0 ? bar / 2 : 0))
                                Text(ScorecardView.toParText(r.toPar))
                                    .font(TVFont.make(18 * k, .heavy))
                                    .offset(y: r.toPar > 0 ? -bar - 14 * k : bar + 14 * k)
                            }
                            .frame(height: h)
                            Text(df.string(from: r.startedAt)).font(TVFont.make(14 * k, .semibold)).opacity(0.6)
                            Text(String(r.course.prefix(8))).font(TVFont.make(13 * k, .medium)).opacity(0.5).lineLimit(1)
                        }
                        .frame(maxWidth: 70 * k)
                    }
                }
            }
        }
        .padding(20 * k)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12 * k).fill(Color.white.opacity(0.05)))
    }

    private func bestCourses(_ h: PlayerHistory, _ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8 * k) {
            Text("BEST ROUND BY COURSE").font(TVFont.make(18 * k, .bold)).opacity(0.6)
            let best = h.bestByCourse
            if best.isEmpty {
                Text("–").font(TVFont.make(24 * k, .medium)).opacity(0.6)
            }
            ForEach(best.indices, id: \.self) { i in
                HStack {
                    Text(best[i].course).font(TVFont.make(24 * k, .semibold))
                    Spacer()
                    Text(ScorecardView.toParText(best[i].round.toPar) + " · \(best[i].round.strokes) putts")
                        .font(TVFont.make(24 * k, .bold)).monospacedDigit()
                }
            }
            if let l = h.longestMadeM {
                Text("Longest holed in a round: " + PlayController.distanceText(l))
                    .font(TVFont.make(20 * k, .medium)).opacity(0.7)
            }
        }
    }

    private func makeBands(_ bands: [RoundSummary.Band], _ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8 * k) {
            Text("ROUNDS · MAKE % BY DISTANCE").font(TVFont.make(18 * k, .bold)).opacity(0.6)
            ForEach(bands.indices, id: \.self) { i in
                let b = bands[i]
                HStack(spacing: 12 * k) {
                    Text(b.label).font(TVFont.make(22 * k, .semibold)).frame(width: 120 * k, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.1))
                            Capsule().fill(Self.lime).frame(width: g.size.width * CGFloat(b.makeRate ?? 0))
                        }
                    }
                    .frame(height: 14 * k)
                    Text(b.attempts > 0 ? "\(b.makes)/\(b.attempts)" : "–")
                        .font(TVFont.make(20 * k, .bold)).monospacedDigit()
                        .frame(width: 90 * k, alignment: .trailing)
                }
            }
        }
    }

    // MARK: Putting

    private struct Column {
        var title: String
        var width: CGFloat
        var value: @MainActor (PuttStats.Line) -> String
    }

    @MainActor private static let columns: [Column] = [
        Column(title: "PUTTS", width: 100) { "\($0.putts)" },
        Column(title: "MADE", width: 110) { $0.putts > 0 ? ProfileView.pct($0.makeRate) : "–" },
        Column(title: "≤ 3 FT", width: 110) { $0.putts > 0 ? ProfileView.pct($0.insideThreeRate) : "–" },
        Column(title: "AVG LEAVE", width: 160) { $0.averageLeaveM.map(PlayController.lengthText) ?? "–" },
        Column(title: "LONG / SHORT", width: 190) { l in
            guard let a = l.averageLongM else { return "–" }
            if abs(a) < Units.meters(fromInches: 0.5) { return "pin high" }
            return PlayController.lengthText(a) + (a > 0 ? " long" : " short")
        },
        Column(title: "MISS SHORT", width: 150) { $0.misses > 0 ? ProfileView.pct($0.shortRate) : "–" },
        Column(title: "MISS L / R", width: 150) { l in
            guard let a = l.averageLeftM else { return "–" }
            if abs(a) < Units.meters(fromInches: 0.5) { return "center" }
            return PlayController.lengthText(a) + (a > 0 ? " L" : " R")
        },
        Column(title: "START LINE", width: 150) { $0.averageStartRad.map(PlayController.startLineText) ?? "–" },
        Column(title: "± SPREAD", width: 130) { l in
            l.startSpreadRad.map { String(format: "%.1f°", Units.degrees(fromRadians: $0)) } ?? "–"
        },
        Column(title: "SG / PUTT", width: 130) { l in
            l.putts > 0 ? l.strokesGainedPerPutt.map { String(format: "%+.2f", $0) } ?? "–" : "–"
        },
    ]

    private func puttingTab(_ s: PuttStats, _ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row("DISTANCE", Self.columns.map(\.title), header: true, k)
            ForEach(s.bands.indices, id: \.self) { i in
                line(s.bands[i], k).background(i % 2 == 0 ? Color.white.opacity(0.04) : Color.clear)
            }
            Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1.5 * k).padding(.vertical, 6 * k)
            line(s.uphill, k)
            line(s.downhill, k).background(Color.white.opacity(0.04))
            line(s.level, k)
            Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1.5 * k).padding(.vertical, 6 * k)
            line(s.total, k, bold: true)
            Text("Leave, long/short and miss L/R average the misses only. Start line is the ball's launch vs your aim; "
                 + "spread is one standard deviation. Strokes gained vs the tour make rates. Uphill/downhill = 2 in or more of rise.")
                .font(TVFont.make(16 * k, .medium))
                .opacity(0.55)
                .padding(.top, 14 * k)
        }
    }

    private func line(_ l: PuttStats.Line, _ k: CGFloat, bold: Bool = false) -> some View {
        row(l.label, Self.columns.map { $0.value(l) }, header: false, bold: bold, dim: l.putts == 0, k)
    }

    private func row(_ label: String, _ values: [String], header: Bool, bold: Bool = false, dim: Bool = false,
                     _ k: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(label)
                .font(TVFont.make((header ? 15 : 24) * k, header || bold ? .heavy : .bold))
                .opacity(header ? 0.6 : 1)
                .frame(width: 150 * k, alignment: .leading)
            ForEach(values.indices, id: \.self) { i in
                Text(values[i])
                    .font(TVFont.make((header ? 15 : 24) * k, header ? .heavy : (bold ? .heavy : .semibold)))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .opacity(header ? 0.6 : 1)
                    .frame(width: Self.columns[i].width * k, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12 * k)
        .padding(.vertical, (header ? 8 : 9) * k)
        .opacity(dim ? 0.4 : 1)
    }

    // MARK: Formatting

    static func pct(_ x: Double?) -> String { x.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    static func num(_ x: Double?, _ f: String) -> String { x.map { String(format: f, $0) } ?? "–" }
    static func toPar(_ x: Double?) -> String {
        guard let x else { return "–" }
        if abs(x) < 0.05 { return "E" }
        return String(format: "%+.1f", x)
    }
}
