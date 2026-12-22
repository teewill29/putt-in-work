import PuttCore
import SwiftUI

/// Quit a round or game (owner, build 79): asks first, since nothing from it is kept.
struct QuitConfirmView: View {
    let kind: PlayController.QuitKind
    var quit: (() -> Void)?
    var keep: (() -> Void)?

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack {
                Color.black.opacity(0.6)
                VStack(spacing: 26 * k) {
                    Text(kind == .round ? "Quit this round?" : "Quit this game?")
                        .font(TVFont.make(72 * k, .heavy))
                    Text(kind == .round ? "Nothing from it is saved: no score, no putts, no stats."
                                        : "Nothing from it is saved: no result, no putts, no stats.")
                        .font(TVFont.make(32 * k, .medium))
                        .opacity(0.85)
                    HStack(spacing: 24 * k) {
                        Text("Keep playing")
                            .font(TVFont.make(34 * k, .semibold))
                            .padding(.horizontal, 40 * k).padding(.vertical, 18 * k)
                            .background(Capsule().fill(Color.white.opacity(0.18)))
                            .tvTap(keep)
                        Text("Quit")
                            .font(TVFont.make(34 * k, .semibold))
                            .padding(.horizontal, 56 * k).padding(.vertical, 18 * k)
                            .background(Capsule().fill(Color(red: 0.80, green: 0.18, blue: 0.16)))
                            .tvTap(quit)
                    }
                    Text("Return = quit · Esc = keep playing")
                        .font(TVFont.make(22 * k, .medium))
                        .opacity(0.6)
                }
                .padding(.horizontal, 70 * k).padding(.vertical, 50 * k)
                .background(RoundedRectangle(cornerRadius: 28 * k).fill(Color.black.opacity(0.82)))
                .overlay(RoundedRectangle(cornerRadius: 28 * k).stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// The name box for adding or renaming a player on the TV (build 79), or the remove question.
struct PlayerEditView: View {
    @ObservedObject var play: PlayController
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            let e = play.playerEdit ?? PlayerEdit()
            let typing = e.removing == nil && !e.noticeOnly
            ZStack {
                Color.black.opacity(0.6)
                VStack(alignment: .leading, spacing: 24 * k) {
                    Text(e.noticeOnly ? (e.forPutter ? "Putters" : "Players") : e.title).font(TVFont.make(60 * k, .heavy))
                    if e.removing != nil {
                        Text(e.forPutter ? "Putts saved with it keep its name." : "Their saved rounds and putts stay on disk but leave the Stats screen.")
                            .font(TVFont.make(28 * k, .medium)).opacity(0.85)
                    } else if typing {
                        TextField("Name", text: Binding(get: { play.playerEdit?.text ?? "" },
                                                        set: { play.playerEdit?.text = $0 }))
                            .textFieldStyle(.plain)
                            .font(TVFont.make(56 * k, .semibold))
                            .padding(.horizontal, 24 * k).padding(.vertical, 14 * k)
                            .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.white.opacity(0.12)))
                            .overlay(RoundedRectangle(cornerRadius: 14 * k).stroke(CourseSelectView.lime, lineWidth: 3 * k))
                            .frame(width: 760 * k)
                            .focused($focused)
                            .onSubmit { play.commitPlayerEdit() }
                            .tvClickArea()
                    }
                    if let err = e.error {
                        Text(err).font(TVFont.make(28 * k, .semibold)).foregroundColor(Color(red: 1, green: 0.55, blue: 0.5))
                    }
                    HStack(spacing: 20 * k) {
                        Spacer()
                        if !e.noticeOnly {
                        Text("Cancel")
                            .font(TVFont.make(30 * k, .semibold))
                            .padding(.horizontal, 36 * k).padding(.vertical, 16 * k)
                            .background(Capsule().fill(Color.white.opacity(0.18)))
                            .tvTap { play.cancelPlayerEdit() }
                        }
                        Text(e.noticeOnly ? "OK" : e.removing != nil ? "Remove" : e.renaming != nil ? "Save" : "Add")
                            .font(TVFont.make(30 * k, .semibold))
                            .foregroundColor(e.removing != nil ? .white : .black)
                            .padding(.horizontal, 48 * k).padding(.vertical, 16 * k)
                            .background(Capsule().fill(e.removing != nil ? Color(red: 0.80, green: 0.18, blue: 0.16) : CourseSelectView.lime))
                            .tvTap { play.commitPlayerEdit() }
                    }
                    Text(typing ? "Type the name · Return = save · Esc = cancel" : "Return = yes · Esc = cancel")
                        .font(TVFont.make(22 * k, .medium)).opacity(0.6)
                }
                .padding(.horizontal, 60 * k).padding(.vertical, 46 * k)
                .frame(width: 900 * k, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 28 * k).fill(Color.black.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 28 * k).stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true } }
        }
    }
}

/// Numbers over the green, sized for reading from 8 ft (CLAUDE.md rule 9).
struct TVHUD: View {
    @ObservedObject var play: PlayController

    var body: some View {
        ZStack {
            screen
            if let n = play.numbers { NumbersView(m: n, actions: play.numbersActions) }
            if let c = play.putterCheckScreen { PutterCheckView(m: c, play: play) }
            if play.playerEdit != nil { PlayerEditView(play: play) }
            if let e = play.exportScreen { ExportView(m: e, play: play) }
            if let q = play.quitConfirm {
                QuitConfirmView(kind: q, quit: { play.confirmQuit() }, keep: { play.cancelQuit() })
            }
        }
        .coordinateSpace(name: "tv")
        .onPreferenceChange(TVClickRects.self) { rects in
            Task { @MainActor in play.hudClickRects = rects }
        }
    }

    @ViewBuilder private var screen: some View {
        if let p = play.profileScreen {
            ProfileView(m: p, actions: play.profileActions)
        } else if let m = play.mainMenu {
            MainMenuView(m: m, actions: play.mainMenuActions)
        } else if let m = play.gameSetupScreen {
            GameSetupView(m: m, actions: play.gameSetupActions)
        } else if let m = play.gameHUD {
            GameHUDView(m: m, actions: play.gameHUDActions)
        } else if let m = play.courseSelect {
            CourseSelectView(model: m, actions: play.courseSelectActions)
        } else if let h = play.roundHUD {
            ZStack {
                RoundHUD(m: h, actions: play.roundHUDActions)
                if let c = play.scorecardScreen {
                    ScorecardView(s: c, actions: play.scorecardActions).transition(.opacity)
                }
            }
        } else {
            playHUD
        }
    }

    private var playHUD: some View {
        GeometryReader { geo in
            let k = max(0.45, geo.size.height / 1080)
            VStack(alignment: .leading, spacing: 0) {
                toolbar(k).padding(.bottom, 14 * k)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4 * k) {
                        Text(play.headerText)
                            .font(TVFont.make(24 * k, .heavy))
                            .tracking(2 * k)
                            .opacity(0.85)
                        Text(play.targetText)
                            .font(TVFont.make(112 * k, .heavy))
                            .monospacedDigit()
                        ForEach(play.infoLines, id: \.self) { line in
                            Text(line)
                                .font(TVFont.make(32 * k, .semibold))
                                .opacity(0.92)
                        }
                        HStack(spacing: 12 * k) {
                            Circle().fill(play.statusColor).frame(width: 20 * k, height: 20 * k)
                            Text(play.statusText).font(TVFont.make(38 * k, .heavy))
                        }
                        .padding(.top, 10 * k)
                    }
                    .modifier(SimPanel(k: k, accent: Color(red: 0.2, green: 0.75, blue: 0.35)))
                    Spacer()
                    if !play.statsLines.isEmpty {
                        VStack(alignment: .trailing, spacing: 6 * k) {
                            ForEach(play.statsLines, id: \.self) { Text($0) }
                        }
                        .font(TVFont.make(30 * k, .semibold))
                        .monospacedDigit()
                        .modifier(SimPanel(k: k, accent: Color(red: 0.95, green: 0.75, blue: 0.2)))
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

    /// Drill and read trainer: the same clickable toolbar as in a round.
    private func toolbar(_ k: CGFloat) -> some View {
        let drill: Bool = !play.modeChoice.isGreen
        let p: PlayController = play
        var items: [TVToolbar.Item] = [.init(symbol: "house.fill", label: "MENU", action: { p.openMenu() })]
        if drill {
            items.append(.init(symbol: "chart.bar.fill", label: "NUMBERS", action: { p.numbersOpen.toggle() }))
            items.append(.init(symbol: "play.circle", label: "REPLAY", action: { p.replayLast() }))
            items.append(.init(symbol: "forward.end.fill", label: "NEXT", action: { p.skip() }))
        } else {
            items.append(.init(symbol: "forward.end.fill", label: play.readAnswer == nil ? "REVEAL" : "NEXT",
                               action: { p.skip() }))
            items.append(.init(symbol: "scope", label: "AIM RESET", action: { p.resetAim() }))
        }
        items.append(.init(symbol: "square.grid.3x3", label: "GRID", on: play.gridVisible,
                           action: { p.gridVisible.toggle() }))
        items.append(.init(symbol: play.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", label: "SOUND",
                           on: play.soundOn, action: { p.soundOn.toggle() }))
        return TVToolbar(items: items, k: k)
    }

    @ViewBuilder private func card(_ k: CGFloat) -> some View {
        if let r = play.rejection {
            Text(r)
                .font(TVFont.make(48 * k, .heavy))
                .foregroundColor(Color(red: 1, green: 0.45, blue: 0.4))
                .multilineTextAlignment(.center)
                .modifier(SimPanel(k: k, accent: Color(red: 1, green: 0.35, blue: 0.3)))
        } else if play.modeChoice == .read {
            if let a = play.readAnswer, !play.rolling { readCard(a, k) }
        } else if let p = play.lastPutt, !play.rolling {
            resultCard(headline: PlayController.resultText(p), color: PlayController.resultColor(p), sub: play.climbText,
                       launchSpeedMps: p.launchSpeedMps, startLineRad: p.startLineRad, rolledM: p.rolledM,
                       last: ("Hole", "\(Int(Units.feet(fromMeters: p.targetM).rounded())) ft"), k)
        }
    }

    private func resultCard(headline: String, color: Color, sub: String?, launchSpeedMps: Double, startLineRad: Double,
                            rolledM: Double, last: (String, String), _ k: CGFloat) -> some View {
        VStack(spacing: 12 * k) {
            Text(headline)
                .font(TVFont.make(76 * k, .heavy))
                .foregroundColor(color)
            if let sub {
                Text(sub).font(TVFont.make(40 * k, .bold)).foregroundColor(.white)
            }
            HStack(spacing: 44 * k) {
                stat("Ball speed", String(format: "%.1f mph", launchSpeedMps * 2.236936), k)
                stat("Start line", PlayController.startLineText(startLineRad), k)
                stat("Rolled", PlayController.lengthText(rolledM), k)
                stat(last.0, last.1, k)
            }
        }
        .modifier(SimPanel(k: k, accent: color))
    }

    /// Read trainer: the right read next to his, and (if he putted it) read error vs stroke error.
    private func readCard(_ a: ReadQuiz.Answer, _ k: CGFloat) -> some View {
        let feelErrFt = abs(Units.feet(fromMeters: a.feelErrorM))
        let headline: String
        let color: Color
        if a.holed == true {
            headline = "Holed!"; color = .green
        } else if feelErrFt <= 1 && abs(Units.inches(fromMeters: a.aimErrorM)) <= 2 {
            headline = "Good read"; color = .green
        } else if feelErrFt <= 3 {
            headline = "Close"; color = Color(red: 1, green: 0.85, blue: 0.3)
        } else {
            headline = "Misread"; color = .orange
        }
        func signed(_ m: Double, _ pos: String, _ neg: String) -> String {
            if abs(Units.inches(fromMeters: m)) < 0.5 { return "spot on" }
            let word: String = m > 0 ? pos : neg
            return PlayController.lengthText(m) + " " + word
        }
        return VStack(spacing: 12 * k) {
            Text(headline)
                .font(TVFont.make(76 * k, .heavy))
                .foregroundColor(color)
            Text(rightReadText(a))
                .font(TVFont.make(40 * k, .bold))
            HStack(spacing: 44 * k) {
                stat("Your feel", PlayController.distanceText(a.feelM), k)
                stat("Read error", signed(a.feelErrorM, "long", "short"), k)
                stat("Aim error", signed(a.aimErrorM, "left", "right"), k)
                if let s = a.strokeErrorM, let f = a.strokeFeelM {
                    stat("Your stroke", PlayController.distanceText(f), k)
                    stat("Stroke error", signed(s, "long", "short"), k)
                }
            }
        }
        .modifier(SimPanel(k: k, accent: color))
    }

    private func rightReadText(_ a: ReadQuiz.Answer) -> String {
        let feel: String = PlayController.distanceText(a.rightFeelM)
        let aim: String = PlayController.aimText(a.rightAimM)
        return "Right read: plays like " + feel + " · " + aim
    }

    private func stat(_ label: String, _ value: String, _ k: CGFloat) -> some View {
        VStack(spacing: 2 * k) {
            Text(value).font(TVFont.make(50 * k, .bold))
            Text(label).font(TVFont.make(24 * k, .medium)).opacity(0.75)
        }
    }
}

/// The TV's controls in the putt test window.
struct PlayPanel: View {
    @ObservedObject var play: PlayController
    var matStimpFt: Double?
    /// Build 64's realistic scenery off, for a slow Mac (takes effect the next time the app opens).
    @AppStorage("render.simple") private var simpleGraphics = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    if play.isOpen {
                        Button("Close green") { play.closeTV() }
                    } else {
                        Button("Green on the TV") { play.openTV() }
                            .font(.system(size: 18, weight: .semibold))
                            .controlSize(.large)
                    }
                    Picker("", selection: $play.modeChoice) {
                        ForEach(PlayController.ModeChoice.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 660)
                    .disabled(play.rolling || play.preparing != nil)
                    Toggle("Slope grid (G)", isOn: $play.gridVisible)
                    Toggle("Sound (M)", isOn: $play.soundOn)
                    Slider(value: $play.soundVolume, in: 0...1).frame(width: 110).disabled(!play.soundOn)
                    Toggle("Simple graphics (next launch)", isOn: $simpleGraphics)
                    Spacer()
                }
                HStack(spacing: 10) {
                    if play.modeChoice.isRound {
                        Picker("Course", selection: $play.courseIndex) {
                            ForEach(0..<PlayController.courses.count, id: \.self) { i in Text(PlayController.courses[i].name).tag(i) }
                            Text("New random course").tag(PlayController.courses.count)
                        }
                        .frame(width: 240)
                        .disabled(play.rolling || play.preparing != nil)
                        Stepper(value: $play.gimmeFt, in: 0...10, step: 1) {
                            Text(play.gimmeFt > 0 ? "Gimme \(Int(play.gimmeFt)) ft" : "Gimme off")
                        }
                        Text(play.targetText).font(.system(size: 22, weight: .bold)).frame(minWidth: 60)
                        Button("Aim ←") { play.arrow(left: true) }
                        Button("Aim →") { play.arrow(left: false) }
                        Button("Reset aim (A)") { play.resetAim() }
                        Button("Pick up") { play.pickUp() }
                        Button(play.selecting ? "Start round (Return)" : "Next hole (Return)") { play.skip() }
                        Button("Restart round") { play.newSession() }
                        if play.selecting {
                            // Green speed for the round: set before it starts.
                            Button("−") { play.changeStimp(by: -0.5) }
                            Text(String(format: "stimp %g", play.stimpFt)).font(.system(size: 18, weight: .semibold)).frame(minWidth: 90)
                            Button("+") { play.changeStimp(by: 0.5) }
                        } else {
                            Text(String(format: "stimp %g", play.round?.green.stimpFt ?? play.stimpFt)).foregroundColor(.secondary)
                        }
                    } else if play.modeChoice == .read {
                        Text("Feel").font(.headline)
                        Button("−") { play.changeTarget(byFt: -1) }.disabled(play.readAnswer != nil)
                        Text(PlayController.distanceText(play.readFeelM)).font(.system(size: 22, weight: .bold)).frame(minWidth: 70)
                        Button("+") { play.changeTarget(byFt: 1) }.disabled(play.readAnswer != nil)
                        Button("Aim ←") { play.arrow(left: true) }
                        Button("Aim →") { play.arrow(left: false) }
                        Button("Reset aim (A)") { play.resetAim() }
                        Button(play.readAnswer == nil ? "Check read (Return)" : "Next read (Return)") { play.skip() }
                        Divider().frame(height: 22)
                        Button("−") { play.changeStimp(by: -0.5) }
                        Text(String(format: "stimp %g", play.stimpFt)).font(.system(size: 18, weight: .semibold)).frame(minWidth: 90)
                        Button("+") { play.changeStimp(by: 0.5) }
                        Button("New session") { play.newSession() }
                    } else {
                        Text("Hole").font(.headline)
                        Button("−") { play.changeTarget(byFt: -1) }.disabled(!play.canChangeTarget)
                        Text(play.targetText).font(.system(size: 22, weight: .bold)).frame(minWidth: 60)
                        Button("+") { play.changeTarget(byFt: 1) }.disabled(!play.canChangeTarget)
                        Button(play.modeChoice == .climb ? "Restart climb (Return)" : "Next hole (Return)") { play.skip() }
                        Divider().frame(height: 22)
                        Text("Green").font(.headline)
                        Button("−") { play.changeStimp(by: -0.5) }
                        Text(String(format: "stimp %g", play.stimpFt)).font(.system(size: 18, weight: .semibold)).frame(minWidth: 90)
                        Button("+") { play.changeStimp(by: 0.5) }
                        if let m = matStimpFt {
                            Button(String(format: "Your mat (%.1f)", m)) { play.setStimp(m) }
                                .help("Play at your mat's measured speed: the ball should stop on the TV where it stops on the mat.")
                        }
                        Button("New session") { play.newSession() }
                    }
                    Button("Open sessions folder") { play.openSessionsFolder() }
                    Spacer()
                }
                PlayersRow(play: play)
                if !play.statsLines.isEmpty {
                    Text(play.statsLines.joined(separator: "  ·  ")).font(.callout)
                }
                if let n = play.saveNote { Text(n).font(.callout).foregroundColor(.orange) }
                if !play.screenNote.isEmpty {
                    Text(play.screenNote).font(.callout).foregroundColor(.secondary)
                }
                Text(play.modeChoice == .read
                     ? "Read it like a sim: ↑/↓ = feel distance ±1 ft · ←/→ or click the green = aim · A = aim at the hole · Return = check your read (or putt it on the mat) · stimp applies from the next read"
                     : play.modeChoice.isRound
                     ? "Click the green on the TV to aim · ←/→ = aim half a cup · A = aim at the hole · G = slope grid · Return = next hole when done · B = check for ball"
                     : "↑/↓ = hole ±1 ft · ←/→ = green speed · G = slope grid · Return or Page Down = next hole · B = check for ball")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}

/// The TV's panel look: dark glass with a hairline edge and an optional colored strip on top,
/// like a sim's overlay, instead of plain black boxes.
struct SimPanel: ViewModifier {
    let k: CGFloat
    let accent: Color?

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 30 * k)
            .padding(.vertical, 22 * k)
            .background(
                RoundedRectangle(cornerRadius: 16 * k)
                    .fill(LinearGradient(colors: [Color(white: 0.10).opacity(0.80), Color(white: 0.02).opacity(0.66)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 16 * k).stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
            .overlay(alignment: .top) {
                if let accent {
                    accent.frame(height: 6 * k)
                        .clipShape(RoundedRectangle(cornerRadius: 3 * k))
                        .padding(.horizontal, 16 * k)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 12 * k, y: 4 * k)
    }
}

/// Players in the Mac window: who's putting, add, rename, remove. Each player's rounds and putts
/// are saved in his own folder; the TV's Stats screen shows them.
struct PlayersRow: View {
    @ObservedObject var play: PlayController
    @State private var newName = ""
    @State private var renaming = false
    @State private var renameText = ""
    @State private var confirmRemove = false

    var body: some View {
        HStack(spacing: 10) {
            Text("Player").font(.headline)
            Picker("", selection: Binding(get: { play.roster.currentID },
                                          set: { play.switchPlayer(to: $0) })) {
                ForEach(play.roster.players) { Text($0.name).tag($0.id) }
            }
            .frame(width: 180)
            .disabled(play.rolling)
            if renaming {
                TextField("New name", text: $renameText, onCommit: rename).frame(width: 150)
                Button("Save", action: rename)
                Button("Cancel") { renaming = false }
            } else {
                Button("Rename…") {
                    renameText = play.roster.current.name
                    renaming = true
                }
            }
            Divider().frame(height: 22)
            TextField("New player", text: $newName, onCommit: add).frame(width: 150)
            Button("Add player", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            Divider().frame(height: 22)
            Button("Remove \(play.roster.current.name)…") { confirmRemove = true }
                .disabled(play.roster.players.count < 2)
            Button("Stats on the TV") { play.openProfiles() }.disabled(!play.isOpen)
            if let n = play.playerNote { Text(n).font(.callout).foregroundColor(.orange) }
            Spacer()
        }
        .alert("Remove \(play.roster.current.name)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { play.removePlayer(play.roster.currentID) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their saved rounds and putts stay on disk in the Players folder, but the app stops showing them.")
        }
    }

    private func add() {
        let name = newName
        if play.addPlayer(name) == nil {
            newName = ""
            if let p = play.roster.players.last { play.switchPlayer(to: p.id) }
        }
    }

    private func rename() {
        if play.renamePlayer(play.roster.currentID, to: renameText) == nil { renaming = false }
    }
}
