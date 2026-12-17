import SwiftUI

/// What the main menu shows, as plain values (the CI snapshot renders it too).
struct MainMenuModel {
    var selected: Int
    /// When the mat's marks were last set or checked; nil = never.
    var matCheckedAt: Date?
    var launchedAt: Date
    /// "Ridge · thru 5" while a round is going.
    var roundInProgress: String?
    var courseNames: [String]
    /// Who's playing now.
    var playerName = "Player 1"
    var playerCount = 1
    /// "Darts · Player 1 and Player 2" while a game is going.
    var gameInProgress: String?

    var marksDone: Bool { matCheckedAt.map { $0 >= launchedAt } ?? false }
}

struct MainMenuActions {
    var pick: (Int) -> Void
    var exit: () -> Void
}

/// The TV's main menu (owner's reference, Dec 16 2026): the course behind, a big title for the
/// highlighted card, and a row of big cards. Setup is a card of its own because the owner sets
/// the mat's marks every time he opens the app; it shows whether that's done.
struct MainMenuView: View {
    let m: MainMenuModel
    var actions: MainMenuActions?

    static let lime = CourseSelectView.lime
    /// Card order matches PlayController.MenuItem.
    static let statsIndex = 4
    static let setupIndex = 5

    private struct Card {
        var title: String
        var subtitle: String
        var symbol: String
        var colors: [Color]
        var detail: String
    }

    private var cards: [Card] {
        let setupDetail: String
        if m.marksDone, let t = m.matCheckedAt {
            let f = DateFormatter()
            f.timeStyle = .short
            setupDetail = "Marks set at " + f.string(from: t)
        } else {
            setupDetail = "Set today's marks"
        }
        return [
            Card(title: "Play", subtitle: m.roundInProgress.map { "Round in progress: " + $0 } ?? "18 holes of putting, par 2 and 3",
                 symbol: "flag.fill", colors: [Color(red: 0.16, green: 0.45, blue: 0.22), Color(red: 0.04, green: 0.16, blue: 0.08)],
                 detail: m.courseNames.joined(separator: " · ")),
            Card(title: "Practice", subtitle: "Distance drill and ladders on a flat green", symbol: "scope",
                 colors: [Color(red: 0.15, green: 0.32, blue: 0.50), Color(red: 0.04, green: 0.09, blue: 0.18)],
                 detail: "Same distance · Ladder · Climb · Random"),
            Card(title: "Games", subtitle: m.gameInProgress.map { "Game on: " + $0 } ?? "Circles, Around the World, darts, cup pong and more",
                 symbol: "gamecontroller.fill",
                 colors: [Color(red: 0.55, green: 0.18, blue: 0.20), Color(red: 0.18, green: 0.04, blue: 0.06)],
                 detail: "1 to 4 players"),
            Card(title: "Read", subtitle: "Read the break, then putt it", symbol: "eye.fill",
                 colors: [Color(red: 0.45, green: 0.32, blue: 0.12), Color(red: 0.16, green: 0.10, blue: 0.03)],
                 detail: "Plays-like distance and aim"),
            Card(title: "Stats", subtitle: "Every player's rounds and putts, and how they're trending",
                 symbol: "chart.line.uptrend.xyaxis",
                 colors: [Color(red: 0.38, green: 0.20, blue: 0.48), Color(red: 0.12, green: 0.05, blue: 0.17)],
                 detail: "Playing as " + m.playerName + (m.playerCount > 1 ? " · \(m.playerCount) players" : "")),
            Card(title: "Setup", subtitle: "Camera and mat marks: check them every time you open",
                 symbol: "camera.viewfinder",
                 colors: [Color(red: 0.32, green: 0.32, blue: 0.36), Color(red: 0.08, green: 0.08, blue: 0.10)],
                 detail: setupDetail)]
    }

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            let all = cards
            let sel = all[min(max(0, m.selected), all.count - 1)]
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color.black.opacity(0.65), Color.black.opacity(0.15), Color.black.opacity(0.75)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 0) {
                    topBar(k)
                    VStack(alignment: .leading, spacing: 10 * k) {
                        Text(sel.title.uppercased())
                            .font(TVFont.make(150 * k, .heavy))
                            .tracking(4 * k)
                        Text(sel.subtitle)
                            .font(TVFont.make(34 * k, .medium))
                            .opacity(0.85)
                    }
                    .padding(.top, 70 * k)
                    .padding(.leading, 70 * k)
                    Spacer()
                    HStack(spacing: 28 * k) {
                        ForEach(all.indices, id: \.self) { i in
                            card(all[i], index: i, k)
                                .tvTap(pick(i))
                        }
                    }
                    .padding(.horizontal, 70 * k)
                    Text("←/→ choose · Return open · Esc closes the green" + quitHint)
                        .font(TVFont.make(20 * k, .medium))
                        .opacity(0.6)
                        .padding(.leading, 70 * k)
                        .padding(.vertical, 26 * k)
                }
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Q on the Play or Games card quits what's in progress there (build 79).
    private var quitHint: String {
        if m.selected == 0, m.roundInProgress != nil { return " · Q quits the round in progress" }
        if m.selected == 2, m.gameInProgress != nil { return " · Q quits the game in progress" }
        return ""
    }

    private func pick(_ i: Int) -> (() -> Void)? {
        guard let a = actions else { return nil }
        return { a.pick(i) }
    }

    private func topBar(_ k: CGFloat) -> some View {
        HStack {
            Label("Close", systemImage: "xmark")
                .font(TVFont.make(22 * k, .semibold))
                .padding(.horizontal, 22 * k)
                .padding(.vertical, 12 * k)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .tvTap(actions?.exit)
            Label(m.playerName, systemImage: "person.fill")
                .font(TVFont.make(22 * k, .semibold))
                .lineLimit(1)
                .padding(.horizontal, 22 * k)
                .padding(.vertical, 12 * k)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .tvTap(pick(MainMenuView.statsIndex))
            Spacer()
            Wordmark(k: k)
            Spacer()
            Label(m.marksDone ? "Marks set" : "Marks not set", systemImage: m.marksDone ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(TVFont.make(22 * k, .semibold))
                .foregroundColor(m.marksDone ? Self.lime : Color(red: 1, green: 0.7, blue: 0.3))
                .padding(.horizontal, 22 * k)
                .padding(.vertical, 12 * k)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .tvTap(pick(MainMenuView.setupIndex))
        }
        .padding(.horizontal, 40 * k)
        .padding(.top, 30 * k)
    }

    private func card(_ c: Card, index: Int, _ k: CGFloat) -> some View {
        let selected: Bool = index == m.selected
        let warn: Bool = index == Self.setupIndex && !m.marksDone
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: c.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: c.symbol)
                    .font(TVFont.make(120 * k, .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.4), radius: 10 * k)
                if warn {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 34 * k))
                                .foregroundColor(Color(red: 1, green: 0.7, blue: 0.3))
                                .padding(18 * k)
                        }
                        Spacer()
                    }
                }
            }
            .frame(height: 260 * k)
            VStack(alignment: .leading, spacing: 6 * k) {
                Text(c.title.uppercased()).font(TVFont.make(38 * k, .heavy))
                Text(c.detail)
                    .font(TVFont.make(19 * k, .semibold))
                    .foregroundColor(warn ? Color(red: 1, green: 0.7, blue: 0.3) : (index == Self.setupIndex ? Self.lime : .white.opacity(0.75)))
                    .lineLimit(2)
            }
            .padding(22 * k)
            .frame(maxWidth: .infinity, minHeight: 130 * k, alignment: .topLeading)
            .background(Color.black.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 18 * k))
        .overlay(RoundedRectangle(cornerRadius: 18 * k)
            .stroke(selected ? Self.lime : Color.white.opacity(0.15), lineWidth: (selected ? 5 : 1.5) * k))
        .scaleEffect(selected ? 1.04 : 1)
        .shadow(color: selected ? Self.lime.opacity(0.35) : .black.opacity(0.4), radius: (selected ? 24 : 12) * k)
    }
}

/// Putt In Work's own wordmark: a ball dropping into a cup ring, then the name.
struct Wordmark: View {
    let k: CGFloat

    var body: some View {
        HStack(spacing: 14 * k) {
            ZStack {
                Circle().stroke(CourseSelectView.lime, lineWidth: 4 * k).frame(width: 46 * k, height: 46 * k)
                Circle().fill(Color.white).frame(width: 20 * k, height: 20 * k).offset(x: 6 * k, y: -6 * k)
            }
            HStack(spacing: 8 * k) {
                Text("PUTT").font(TVFont.make(34 * k, .heavy))
                Text("IN WORK").font(TVFont.make(34 * k, .light))
            }
            .tracking(3 * k)
        }
    }
}
