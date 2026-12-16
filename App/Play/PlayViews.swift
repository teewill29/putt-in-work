import PuttCore
import SwiftUI

/// Numbers over the green, sized for reading from 8 ft (CLAUDE.md rule 9).
struct TVHUD: View {
    @ObservedObject var play: PlayController

    var body: some View {
        if let m = play.courseSelect {
            CourseSelectView(model: m)
        } else {
            playHUD
        }
    }

    private var playHUD: some View {
        GeometryReader { geo in
            let k = max(0.45, geo.size.height / 1080)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4 * k) {
                        Text(play.headerText)
                            .font(.system(size: 24 * k, weight: .heavy))
                            .tracking(2 * k)
                            .opacity(0.85)
                        Text(play.targetText)
                            .font(.system(size: 112 * k, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                        ForEach(play.infoLines, id: \.self) { line in
                            Text(line)
                                .font(.system(size: 32 * k, weight: .semibold))
                                .opacity(0.92)
                        }
                        HStack(spacing: 12 * k) {
                            Circle().fill(play.statusColor).frame(width: 20 * k, height: 20 * k)
                            Text(play.statusText).font(.system(size: 38 * k, weight: .heavy))
                        }
                        .padding(.top, 10 * k)
                    }
                    .modifier(SimPanel(k: k, accent: Color(red: 0.2, green: 0.75, blue: 0.35)))
                    Spacer()
                    if !play.statsLines.isEmpty {
                        VStack(alignment: .trailing, spacing: 6 * k) {
                            ForEach(play.statsLines, id: \.self) { Text($0) }
                        }
                        .font(.system(size: 30 * k, weight: .semibold))
                        .monospacedDigit()
                        .modifier(SimPanel(k: k, accent: Color(red: 0.95, green: 0.75, blue: 0.2)))
                    }
                }
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 16 * k) {
                        card(k)
                        // Between holes (holed, gimme or picked up) the scorecard pops up; at the end, the summary too.
                        if let r = play.round, play.modeChoice.isRound, r.holeDone, !play.rolling {
                            scorecard(r, k)
                            if r.isFinished, let s = play.summary { summaryCard(s, k) }
                        }
                    }
                    Spacer()
                }
            }
            .foregroundColor(.white)
            .padding(36 * k)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder private func card(_ k: CGFloat) -> some View {
        if let r = play.rejection {
            Text(r)
                .font(.system(size: 48 * k, weight: .heavy))
                .foregroundColor(Color(red: 1, green: 0.45, blue: 0.4))
                .multilineTextAlignment(.center)
                .modifier(SimPanel(k: k, accent: Color(red: 1, green: 0.35, blue: 0.3)))
        } else if play.modeChoice.isRound {
            if let p = play.lastGreenPutt, !play.rolling {
                resultCard(headline: play.lastGreenHeadline, color: PlayController.greenResultColor(p), sub: nil,
                           launchSpeedMps: p.launchSpeedMps, startLineRad: p.startLineRad,
                           rolledM: ((p.holed ? p.cup : p.roll.finalPosition) - p.from).length,
                           last: ("Leave", p.holed ? "—" : PlayController.lengthText(p.leaveM)), k)
            }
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
                .font(.system(size: 76 * k, weight: .heavy, design: .rounded))
                .foregroundColor(color)
            if let sub {
                Text(sub).font(.system(size: 40 * k, weight: .bold)).foregroundColor(.white)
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
                .font(.system(size: 76 * k, weight: .heavy, design: .rounded))
                .foregroundColor(color)
            Text(rightReadText(a))
                .font(.system(size: 40 * k, weight: .bold))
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

    private func scorecard(_ r: Round, _ k: CGFloat) -> some View {
        let card = r.scorecard
        return VStack(spacing: 8 * k) {
            ForEach([0, 9], id: \.self) { start in
                if start < card.count {
                    HStack(spacing: 14 * k) {
                        ForEach(start..<min(start + 9, card.count), id: \.self) { i in
                            VStack(spacing: 2 * k) {
                                Text("\(card[i].hole)").font(.system(size: 20 * k, weight: .medium)).opacity(0.7)
                                Text("\(card[i].strokes)").font(.system(size: 36 * k, weight: .heavy, design: .rounded))
                                    .foregroundColor(card[i].strokes < card[i].par ? .green
                                                     : (card[i].strokes > card[i].par ? .orange : .white))
                            }
                            .frame(minWidth: 40 * k)
                        }
                    }
                }
            }
            Text(scoreLine(r))
                .font(.system(size: 40 * k, weight: .heavy))
        }
        .modifier(SimPanel(k: k, accent: nil))
    }

    private func scoreLine(_ r: Round) -> String {
        let card = r.scorecard
        let total: Int = card.reduce(0) { $0 + $1.strokes }
        let tp: Int = r.toPar
        let toPar: String = tp == 0 ? "even" : (tp > 0 ? "+\(tp)" : "\(tp)")
        let thru: String = r.isFinished ? "" : " thru \(card.count)"
        return "Total \(total) · \(toPar)\(thru)"
    }

    /// End of round: strokes gained against the baseline and where the strokes went.
    private func summaryCard(_ s: RoundSummary, _ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8 * k) {
            HStack(spacing: 40 * k) {
                stat("Strokes gained vs \(s.baselineName)", String(format: "%+.1f", s.strokesGained), k)
                stat("Putts", "\(s.strokes)", k)
                stat("1-putts", "\(s.onePutts)", k)
                stat("3-putts", "\(s.threePutts)", k)
                stat("First-putt leave", s.firstPuttLeaveM.map(PlayController.lengthText) ?? "—", k)
            }
            HStack(spacing: 26 * k) {
                ForEach(s.bands.filter { $0.attempts > 0 }, id: \.label) { b in
                    VStack(spacing: 2 * k) {
                        Text(b.label).font(.system(size: 22 * k, weight: .medium)).opacity(0.75)
                        Text("\(b.makes)/\(b.attempts) made").font(.system(size: 28 * k, weight: .bold))
                        Text(String(format: "SG %+.1f", b.strokesGained)).font(.system(size: 28 * k, weight: .bold))
                            .foregroundColor(b.strokesGained >= 0 ? .green : .orange)
                    }
                }
            }
        }
        .modifier(SimPanel(k: k, accent: nil))
    }

    private func stat(_ label: String, _ value: String, _ k: CGFloat) -> some View {
        VStack(spacing: 2 * k) {
            Text(value).font(.system(size: 50 * k, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 24 * k, weight: .medium)).opacity(0.75)
        }
    }
}

/// The TV's controls in the putt test window.
struct PlayPanel: View {
    @ObservedObject var play: PlayController
    var matStimpFt: Double?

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
                        Text(String(format: "stimp %g", play.round?.green.stimpFt ?? play.stimpFt)).foregroundColor(.secondary)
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
