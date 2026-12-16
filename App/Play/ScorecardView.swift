import PuttCore
import SwiftUI

/// What the scorecard screen shows, as plain values (the CI snapshot renders it too).
struct ScorecardScreen {
    var card: Scorecard
    var courseName: String
    var stimpFt: Double
    var gimmeFt: Double
    var maxStrokes: Int
    var finished: Bool
    var holeDone: Bool
    /// The putt that ended the hole ("Holed! Birdie", "Bogey (gimme)").
    var headline: String
    var headlineColor: Color
    var summary: RoundSummary?
    var statsTab: Bool
    var date = Date()
}

/// Taps on the scorecard; nil = inert (snapshot).
struct ScorecardActions {
    var next: () -> Void
    var playAgain: () -> Void
    var showStats: (Bool) -> Void
    var close: () -> Void
}

/// The scorecard after every hole and at the end (owner's reference, Dec 16 2026): a dark header
/// with the course and buttons, a white card with par, first-putt length and putts per hole, front
/// and back nine totals, circles under par and squares over, and the round's settings underneath.
/// Strokes gained and the rest live on the Statistics tab, never on the card itself.
struct ScorecardView: View {
    let s: ScorecardScreen
    var actions: ScorecardActions?

    static let ink = Color(red: 0.08, green: 0.10, blue: 0.09)
    static let paper = Color(red: 0.96, green: 0.97, blue: 0.95)
    static let red = Color(red: 0.70, green: 0.12, blue: 0.14)
    static let lime = CourseSelectView.lime

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack {
                Color.black.opacity(0.35)
                VStack(spacing: 18 * k) {
                    if !s.headline.isEmpty {
                        Text(s.headline)
                            .font(.system(size: 64 * k, weight: .heavy, design: .rounded))
                            .foregroundColor(s.headlineColor)
                            .shadow(color: .black.opacity(0.6), radius: 8 * k)
                    }
                    VStack(spacing: 0) {
                        header(k)
                        if s.statsTab { StatisticsView(summary: s.summary, card: s.card, k: k) } else { table(k) }
                        settings(k)
                    }
                    .frame(width: min(geo.size.width - 80 * k, 1800 * k))
                    .clipShape(RoundedRectangle(cornerRadius: 18 * k))
                    .shadow(color: .black.opacity(0.5), radius: 24 * k, y: 8 * k)
                    .tvClickArea()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: Header

    private func header(_ k: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 18 * k) {
            VStack(alignment: .leading, spacing: 4 * k) {
                Text(s.courseName.uppercased())
                    .font(.system(size: 36 * k, weight: .bold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 20 * k, weight: .semibold))
                    .opacity(0.7)
            }
            .frame(width: 520 * k, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 6 * k) {
                tab("Scorecard", "list.number", selected: !s.statsTab, k).tvTap(act { $0.showStats(false) })
                tab("Statistics", "chart.bar.fill", selected: s.statsTab, k).tvTap(act { $0.showStats(true) })
            }
            .padding(5 * k)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            Spacer(minLength: 0)
            HStack(spacing: 14 * k) {
                if s.finished {
                    pill("Play again", "arrow.counterclockwise", k).tvTap(actions?.playAgain)
                } else if s.holeDone {
                    pill("Next hole", "return", k).tvTap(actions?.next)
                }
                Image(systemName: "xmark")
                    .font(.system(size: 30 * k, weight: .semibold))
                    .frame(width: 60 * k, height: 60 * k)
                    .tvTap(actions?.close)
            }
            .frame(width: 520 * k, alignment: .trailing)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 36 * k)
        .padding(.vertical, 22 * k)
        .background(Self.ink)
    }

    private func act(_ f: @escaping (ScorecardActions) -> Void) -> (() -> Void)? {
        guard let a = actions else { return nil }
        return { f(a) }
    }

    private var subtitle: String {
        if s.finished { return "Final · " + Self.toParText(s.card.total.toPar) }
        let t = s.card.total
        return t.played > 0 ? Self.toParText(t.toPar) + " thru \(t.played)" : "Hole \(s.card.currentHole)"
    }

    static func toParText(_ d: Int) -> String { d == 0 ? "Even" : (d > 0 ? "+\(d)" : "\(d)") }

    private func tab(_ title: String, _ symbol: String, selected: Bool, _ k: CGFloat) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 24 * k, weight: .bold))
            .foregroundColor(selected ? .black : .white.opacity(0.8))
            .padding(.horizontal, 26 * k)
            .padding(.vertical, 12 * k)
            .background(Capsule().fill(selected ? Self.lime : Color.clear))
    }

    private func pill(_ title: String, _ symbol: String, _ k: CGFloat) -> some View {
        HStack(spacing: 10 * k) {
            Text(title).font(.system(size: 24 * k, weight: .bold))
            Image(systemName: symbol).font(.system(size: 20 * k, weight: .bold))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 26 * k)
        .padding(.vertical, 13 * k)
        .background(Capsule().fill(Color.white.opacity(0.12)))
        .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1.5 * k))
    }

    // MARK: Table

    private enum Column: Hashable {
        case hole(Int)
        case out, inn, total
    }

    private var columns: [Column] {
        let n = s.card.holes.count
        var c: [Column] = (0..<min(9, n)).map { Column.hole($0) }
        c.append(.out)
        if n > 9 {
            c += (9..<n).map { Column.hole($0) }
            c.append(.inn)
        }
        c.append(.total)
        return c
    }

    private func table(_ k: CGFloat) -> some View {
        let label: CGFloat = 170 * k
        return VStack(spacing: 0) {
            row("HOLE", label, dark: true, k) { c in Text(self.holeTitle(c)) }
            row("PAR", label, dark: false, k) { c in Text(self.parText(c)) }
            row("FEET", label, dark: false, k) { c in Text(self.feetText(c)) }
            row("PUTTS", label, dark: false, tall: true, k) { c in self.scoreCell(c, k) }
            Spacer(minLength: 0)
            legend(k)
        }
        .frame(height: 430 * k)
        .background(Self.paper)
    }

    private func row<Cell: View>(_ title: String, _ labelW: CGFloat, dark: Bool, tall: Bool = false, _ k: CGFloat,
                                 @ViewBuilder cell: @escaping (Column) -> Cell) -> some View {
        HStack(spacing: 0) {
            Text(title)
                .font(.system(size: 24 * k, weight: .bold))
                .frame(width: labelW, alignment: .leading)
                .padding(.leading, 30 * k)
            ForEach(columns, id: \.self) { c in
                cell(c)
                    .font(.system(size: (isTotal(c) ? 28 : 27) * k, weight: isTotal(c) || dark ? .bold : .medium))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .frame(height: (tall ? 84 : 62) * k)
                    .background(columnShade(c, dark: dark))
            }
        }
        .foregroundColor(dark ? .white : Self.ink)
        .background(dark ? Color(red: 0.16, green: 0.18, blue: 0.17) : Color.clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1) }
    }

    private func isTotal(_ c: Column) -> Bool {
        if case .hole = c { return false }
        return true
    }

    private func columnShade(_ c: Column, dark: Bool) -> Color {
        if case .hole(let i) = c, i + 1 == s.card.currentHole, !s.finished {
            return Self.lime.opacity(dark ? 0.45 : 0.22)
        }
        return isTotal(c) && !dark ? Color.black.opacity(0.05) : Color.clear
    }

    private func total(_ c: Column) -> Scorecard.Total? {
        switch c {
        case .hole: return nil
        case .out: return s.card.front
        case .inn: return s.card.back
        case .total: return s.card.total
        }
    }

    private func holeTitle(_ c: Column) -> String {
        switch c {
        case .hole(let i): return "\(i + 1)"
        case .out: return "OUT"
        case .inn: return "IN"
        case .total: return "TOT"
        }
    }

    private func parText(_ c: Column) -> String {
        if case .hole(let i) = c { return "\(s.card.holes[i].par)" }
        return total(c).map { "\($0.par)" } ?? ""
    }

    private func feetText(_ c: Column) -> String {
        let m: Double
        if case .hole(let i) = c { m = s.card.holes[i].distanceM } else { m = total(c)?.distanceM ?? 0 }
        return m > 0 ? "\(Int(Units.feet(fromMeters: m).rounded()))" : "–"
    }

    @ViewBuilder private func scoreCell(_ c: Column, _ k: CGFloat) -> some View {
        if case .hole(let i) = c {
            let h = s.card.holes[i]
            if let n = h.strokes, let mark = h.mark {
                ScoreMark(strokes: n, mark: mark, gimme: h.gimme, pickedUp: h.pickedUp, k: k)
            } else {
                Text("")
            }
        } else if let t = total(c), let n = t.strokes {
            Text("\(n)").font(.system(size: 32 * k, weight: .heavy))
        } else {
            Text("")
        }
    }

    private func legend(_ k: CGFloat) -> some View {
        HStack(spacing: 30 * k) {
            legendItem(.birdie, "Birdie", k)
            legendItem(.eagleOrBetter, "Eagle", k)
            legendItem(.bogey, "Bogey", k)
            legendItem(.doubleOrWorse, "Double+", k)
            HStack(spacing: 8 * k) {
                Circle().fill(Self.lime).frame(width: 12 * k, height: 12 * k)
                Text("Gimme")
            }
            HStack(spacing: 8 * k) {
                Text("PU").font(.system(size: 14 * k, weight: .heavy)).foregroundColor(Self.red)
                Text("Picked up")
            }
            Spacer()
        }
        .font(.system(size: 19 * k, weight: .medium))
        .foregroundColor(Self.ink.opacity(0.65))
        .padding(.horizontal, 30 * k)
        .padding(.bottom, 18 * k)
    }

    private func legendItem(_ m: Scorecard.Mark, _ title: String, _ k: CGFloat) -> some View {
        HStack(spacing: 8 * k) {
            ScoreMark(strokes: 0, mark: m, gimme: false, pickedUp: false, k: k * 0.55, blank: true)
            Text(title)
        }
    }

    // MARK: Round settings

    private func settings(_ k: CGFloat) -> some View {
        let f = DateFormatter()
        f.dateStyle = .medium
        let items: [(String, String)] = [
            ("GAME", "Stroke play · putts"), ("STIMP", String(format: "%g", s.stimpFt)),
            ("GIMMES", s.gimmeFt > 0 ? String(format: "inside %g ft", s.gimmeFt) : "off"),
            ("PICK UP", "after \(s.maxStrokes)"), ("PAR", "2, or 3 from 50 ft"), ("DATE", f.string(from: s.date))]
        return VStack(alignment: .leading, spacing: 8 * k) {
            Text("ROUND SETTINGS").font(.system(size: 20 * k, weight: .bold)).foregroundColor(.white)
            HStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { i in
                    HStack(spacing: 8 * k) {
                        Text(items[i].0 + ":").font(.system(size: 18 * k, weight: .bold)).opacity(0.6)
                        Text(items[i].1).font(.system(size: 18 * k, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundColor(.white)
        }
        .padding(.horizontal, 30 * k)
        .padding(.vertical, 16 * k)
        .background(Self.ink)
    }
}

/// One hole's score: red circle under par (two for eagle), dark square over (two for double+),
/// plain at par. A lime dot marks a gimme, "PU" a pick-up.
struct ScoreMark: View {
    let strokes: Int
    let mark: Scorecard.Mark
    let gimme: Bool
    let pickedUp: Bool
    let k: CGFloat
    var blank = false

    var body: some View {
        let d: CGFloat = 56 * k
        ZStack {
            switch mark {
            case .eagleOrBetter:
                Circle().fill(ScorecardView.red).frame(width: d, height: d)
                Circle().stroke(ScorecardView.red, lineWidth: 3 * k).frame(width: d + 14 * k, height: d + 14 * k)
            case .birdie:
                Circle().fill(ScorecardView.red).frame(width: d, height: d)
            case .par:
                EmptyView()
            case .bogey:
                Rectangle().fill(ScorecardView.ink).frame(width: d - 4 * k, height: d - 4 * k)
            case .doubleOrWorse:
                Rectangle().fill(ScorecardView.ink).frame(width: d - 4 * k, height: d - 4 * k)
                Rectangle().stroke(ScorecardView.ink, lineWidth: 3 * k).frame(width: d + 10 * k, height: d + 10 * k)
            }
            if !blank {
                Text("\(strokes)")
                    .font(.system(size: 30 * k, weight: .bold))
                    .foregroundColor(mark == .par ? ScorecardView.ink : .white)
            }
        }
        .frame(width: d + 16 * k, height: d + 16 * k)
        .overlay(alignment: .bottomTrailing) {
            if gimme { Circle().fill(ScorecardView.lime).frame(width: 14 * k, height: 14 * k) }
        }
        .overlay(alignment: .topTrailing) {
            if pickedUp {
                Text("PU").font(.system(size: 13 * k, weight: .heavy)).foregroundColor(ScorecardView.red)
            }
        }
    }
}

/// The Statistics tab: strokes gained and where the putts went, over the holes finished.
struct StatisticsView: View {
    let summary: RoundSummary?
    let card: Scorecard
    let k: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 26 * k) {
            if let s = summary {
                HStack(spacing: 18 * k) {
                    tile(String(format: "%+.1f", s.strokesGained), "Strokes gained", "vs " + s.baselineName,
                         color: s.strokesGained >= 0 ? Color(red: 0.1, green: 0.55, blue: 0.25) : ScorecardView.red)
                    tile("\(s.strokes)", "Putts", String(format: "%.2f per hole", Double(s.strokes) / Double(max(1, s.holes))))
                    tile("\(s.onePutts)", "1-putts", "of \(s.holes) holes")
                    tile("\(s.threePutts)", "3-putts", s.threePutts == 0 ? "none" : "3 or more")
                    tile(s.firstPuttLeaveM.map(PlayController.lengthText) ?? "–", "First-putt leave", "average")
                    tile("\(scoreCount { $0 == .birdie || $0 == .eagleOrBetter })", "Birdies", "\(scoreCount { $0 == .par }) pars")
                }
                Text("MAKES AND STROKES GAINED BY DISTANCE")
                    .font(.system(size: 20 * k, weight: .bold))
                    .foregroundColor(ScorecardView.ink.opacity(0.6))
                HStack(spacing: 18 * k) {
                    ForEach(s.bands, id: \.label) { b in band(b) }
                }
            } else {
                Text("Finish a hole to see statistics.")
                    .font(.system(size: 30 * k, weight: .semibold))
                    .foregroundColor(ScorecardView.ink.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .padding(30 * k)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 430 * k)
        .background(ScorecardView.paper)
        .foregroundColor(ScorecardView.ink)
    }

    private func scoreCount(_ f: (Scorecard.Mark) -> Bool) -> Int {
        card.holes.compactMap(\.mark).filter(f).count
    }

    private func tile(_ value: String, _ title: String, _ sub: String, color: Color = ScorecardView.ink) -> some View {
        VStack(alignment: .leading, spacing: 4 * k) {
            Text(value).font(.system(size: 52 * k, weight: .heavy, design: .rounded)).foregroundColor(color)
            Text(title.uppercased()).font(.system(size: 19 * k, weight: .bold))
            Text(sub).font(.system(size: 17 * k, weight: .medium)).opacity(0.6)
        }
        .padding(18 * k)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.black.opacity(0.05)))
    }

    private func band(_ b: RoundSummary.Band) -> some View {
        let sgColor: Color = b.strokesGained >= 0 ? Color(red: 0.1, green: 0.55, blue: 0.25) : ScorecardView.red
        let rate: String = b.makeRate.map { String(format: "%.0f%%", $0 * 100) } ?? "–"
        return VStack(alignment: .leading, spacing: 4 * k) {
            Text(b.label).font(.system(size: 22 * k, weight: .bold))
            Text(b.attempts > 0 ? "\(b.makes)/\(b.attempts) made · \(rate)" : "no putts")
                .font(.system(size: 19 * k, weight: .medium)).opacity(0.75)
            Text(b.attempts > 0 ? String(format: "SG %+.2f", b.strokesGained) : " ")
                .font(.system(size: 26 * k, weight: .heavy)).foregroundColor(sgColor)
        }
        .padding(16 * k)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.black.opacity(0.05)))
    }
}
