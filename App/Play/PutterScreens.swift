import AppKit
import PuttCore
import SwiftUI

/// Putters on disk: Application Support/Putt In Work/Players/putters.json (build 82).
enum PutterStore {
    static var url: URL { PlayerStore.root.appendingPathComponent("putters.json") }

    static func load() -> PutterRack {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let r = try? d.decode(PutterRack.self, from: data) { return r }
        return PutterRack()
    }

    /// nil when saved, else what went wrong.
    static func save(_ r: PutterRack) -> String? {
        do {
            try FileManager.default.createDirectory(at: PlayerStore.root, withIntermediateDirectories: true)
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            e.dateEncodingStrategy = .iso8601
            try e.encode(r).write(to: url, options: .atomic)
            return nil
        } catch {
            return "Couldn't save the putters: \(error.localizedDescription)"
        }
    }
}

/// The putter check on the TV (owner, Dec 21 2026): putt on the mat, type where the ball stopped.
/// The tape readings give the mat's speed as the camera reads this putter; the same mat read
/// through two putters should come out the same, so a difference shows the camera reading one of
/// them wrong.
struct PutterCheck {
    struct Row: Identifiable {
        var id: Int
        var rollOutSpeedMps: Double
        var launchSpeedMps: Double
        var cameraDecelMps2: Double?
        var restM: Double?
    }

    var putterID: UUID
    /// Newest first.
    var rows: [Row] = []
    var text = ""
    var message: String?
    var nextID = 1

    /// The putt a tape reading goes with: the newest, if it has none yet.
    var awaiting: Int? { rows.first.flatMap { $0.restM == nil ? $0.id : nil } }
}

/// What the putter check screen shows.
struct PutterCheckModel {
    struct Row {
        var number: Int
        var speed: String
        var predicted: String
        var tape: String
        var miss: String
    }

    var putterName: String
    var rows: [Row]
    var awaiting: Bool
    var message: String?
    var matLine: String
    var compareLines: [String]
    var learnedLine: String
}

extension PlayController {
    /// The putter of whoever's putting: the player who's up in a round, else the one playing.
    var currentPutter: Putter { rack.putter(for: activePlayerID) }

    /// The camera fits with the playing player's putter, and the session files name it.
    func applyPutter() {
        let p = currentPutter
        if let seat = activeSeat { seat.store?.putterName = p.name } else { store.putterName = p.name }
        onPutter?(p.name, p.profile)
    }

    private func savePutters() {
        if let note = PutterStore.save(rack) { playerNote = note }
    }

    /// Every measured putt: the playing putter learns its launch from the ones the camera saw well.
    func learnLaunch(_ report: ShotReport) {
        guard let m = report.measurement, activePlayerID != GameSetup.guestID else { return }
        var p = currentPutter
        guard p.learn(from: m) else { return }
        rack.update(p)
        savePutters()
        applyPutter()
    }

    static func putterNote(_ p: Putter) -> String {
        let n = p.samples.count
        let prof = p.profile
        let learned = n == 0 ? "Nothing learned yet: putt a few medium putts (4–6 mph) the camera follows all the way"
            : "Learned from \(n) putt\(n == 1 ? "" : "s")"
        return learned + String(format: " · rolls at %.2f of skid speed, skids at %.1f m/s²", prof.rollFraction, prof.skidDecelMps2)
    }

    // MARK: Assigning and naming (Stats screen)

    func cyclePutter(_ i: Int) {
        guard roster.players.indices.contains(i) else { return }
        guard rack.putters.count > 1 else {
            beginAddPutter(i)
            return
        }
        rack.cycle(for: roster.players[i].id)
        savePutters()
        applyPutter()
    }

    /// The putter added goes to the highlighted player.
    func beginAddPutter(_ i: Int) {
        guard roster.players.indices.contains(i) else { return }
        playerEdit = PlayerEdit(renaming: nil, removing: nil, text: "", error: nil, noticeOnly: false, forPutter: true)
        putterEditPlayer = roster.players[i].id
        focusTV()
    }

    func beginRenamePutter(_ i: Int) {
        guard roster.players.indices.contains(i) else { return }
        let p = rack.putter(for: roster.players[i].id)
        playerEdit = PlayerEdit(renaming: p.id, removing: nil, text: p.name, error: nil, noticeOnly: false, forPutter: true)
        focusTV()
    }

    func commitPutterEdit(_ e: PlayerEdit) {
        var r = rack
        let result: Result<Putter, PuttError>
        if let id = e.renaming {
            result = r.rename(id, to: e.text)
        } else {
            result = r.add(name: e.text, for: putterEditPlayer ?? roster.currentID)
        }
        switch result {
        case .failure(let err):
            playerEdit?.error = err.description
        case .success:
            rack = r
            savePutters()
            applyPutter()
            playerEdit = nil
            putterEditPlayer = nil
            window?.makeFirstResponder(nil)
        }
    }

    // MARK: The putter check

    /// Checks the highlighted player's putter; that player steps up to putt.
    func openPutterCheck(_ i: Int) {
        guard roster.players.indices.contains(i) else { return }
        let id = roster.players[i].id
        if id != roster.currentID { switchPlayer(to: id) }
        putterCheck = PutterCheck(putterID: rack.putter(for: id).id,
                                  message: "Putt on the mat. When the ball stops, type where it stopped and press Return.")
        applyPutter()
        tvLog("putter check opened: \(currentPutter.name)")
        focusTV()
    }

    func closePutterCheck() {
        putterCheck = nil
        applyPutter()
        window?.makeFirstResponder(nil)
    }

    func putterCheckShot(_ report: ShotReport) {
        guard var c = putterCheck else { return }
        guard let m = report.measurement else {
            c.message = report.rejection ?? "That putt couldn't be read: putt it again."
            putterCheck = c
            return
        }
        // An older putt still without a reading is skipped: only the newest can be taped.
        c.rows.insert(PutterCheck.Row(id: c.nextID, rollOutSpeedMps: m.rollOutSpeedMps, launchSpeedMps: m.speedMps,
                                      cameraDecelMps2: m.decelMps2, restM: nil), at: 0)
        c.nextID += 1
        c.text = ""
        c.message = "Putt #\(c.nextID - 1): type where it stopped, then Return."
        putterCheck = c
        focusTV()
    }

    /// Return: the typed tape reading goes with the newest putt.
    func commitTape() {
        guard var c = putterCheck else { return }
        guard let id = c.awaiting, let i = c.rows.firstIndex(where: { $0.id == id }) else {
            c.message = "Putt first, then type where the ball stopped."
            putterCheck = c
            return
        }
        guard let back = MeasuredLength.meters(from: c.text), back > 0 else {
            c.message = "\"\(c.text)\" isn't a length I can read. Type inches like 47 1/4, or feet and inches like 5' 3\"."
            putterCheck = c
            return
        }
        let rest = MeasuredRoll.restDistanceM(toBackOfBallM: back)
        c.rows[i].restM = rest
        c.text = ""
        c.message = "Putt #\(id): stopped \(MeasuredLength.feetInchesText(meters: rest)) out. Next putt."
        putterCheck = c
        guard var p = rack.putter(id: c.putterID) else { return }
        p.addTape(TapeReading(time: Date(), rollOutSpeedMps: c.rows[i].rollOutSpeedMps, restM: rest,
                              cameraDecelMps2: c.rows[i].cameraDecelMps2))
        rack.update(p)
        savePutters()
        tvLog(String(format: "tape: %@ roll-out %.3f m/s stopped %.3f m", p.name, c.rows[i].rollOutSpeedMps, rest))
    }

    /// Takes the last reading back (a typo).
    func undoTape() {
        guard var c = putterCheck, let i = c.rows.firstIndex(where: { $0.restM != nil }), var p = rack.putter(id: c.putterID),
              !p.tape.isEmpty else { return }
        p.tape.removeLast()
        rack.update(p)
        savePutters()
        c.rows[i].restM = nil
        c.message = "Putt #\(c.rows[i].id)'s reading taken back."
        putterCheck = c
    }

    /// Forgets every tape reading of this putter (a new mat, or the mat moved).
    func clearTape() {
        guard var c = putterCheck, var p = rack.putter(id: c.putterID) else { return }
        p.tape = []
        rack.update(p)
        savePutters()
        for i in c.rows.indices { c.rows[i].restM = nil }
        c.message = "All of \(p.name)'s tape readings cleared."
        putterCheck = c
    }

    var putterCheckScreen: PutterCheckModel? {
        guard let c = putterCheck, let p = rack.putter(id: c.putterID) else { return nil }
        let fit = p.tapeFit
        // Before this putter has a fit, predict with another putter's, or the mat speed set on the Mac.
        let other = rack.putters.filter { $0.id != p.id }.compactMap(\.tapeFit).first
        let matStimp = UserDefaults.standard.object(forKey: "mat.stimpFt") != nil ? PuttTestSession.savedStimpFt : nil
        let roll: FlatRoll? = (fit ?? other)?.roll ?? matStimp.map { FlatRoll(stimpFt: $0) }
        func ftIn(_ m: Double) -> String { MeasuredLength.feetInchesText(meters: m) }
        let rows = c.rows.prefix(10).map { r -> PutterCheckModel.Row in
            let pred = roll.map { $0.stopDistanceM(launchSpeedMps: r.rollOutSpeedMps) }
            var miss = "–"
            if let pred, let t = r.restM {
                let d = t - pred
                miss = String(format: "%+.0f%%", 100 * d / t)
            }
            return PutterCheckModel.Row(number: r.id, speed: PuttTestSession.speedText(r.launchSpeedMps),
                                        predicted: pred.map(ftIn) ?? "–", tape: r.restM.map(ftIn) ?? (r.id == c.awaiting ? "type it" : "–"),
                                        miss: miss)
        }
        var mat = "Needs 2 tape readings for the mat speed."
        if let f = fit {
            mat = String(format: "Your mat as %@ reads it: stimp %.1f from %d putts", p.name, f.stimpFt, f.count)
            mat += f.count >= 3 ? String(format: " · camera's stops within ±%.0f%% (RMS)", 100 * f.rmsRelativeError) : " · 3 or more to check the spread"
        }
        var compare: [String] = []
        for q in rack.putters where q.id != p.id {
            guard let g = q.tapeFit else { continue }
            var line = String(format: "%@: stimp %.1f from %d putts", q.name, g.stimpFt, g.count)
            if let f = fit, f.count >= 5, g.count >= 5 {
                // Same mat: a different reading is the camera. Distance ∝ speed², so speed ∝ √.
                let speedPct = 100 * ((f.rollingResistanceMps2 / g.rollingResistanceMps2).squareRoot() - 1)
                line += abs(speedPct) < 3
                    ? String(format: " · the camera reads both the same (%+.0f%% speed)", speedPct)
                    : String(format: " · the camera reads %@ %.0f%% %@ than %@", p.name, abs(speedPct), speedPct > 0 ? "fast" : "slow", q.name)
            } else {
                line += " · 5 tape readings each to compare"
            }
            compare.append(line)
        }
        if let a = p.cameraDecelMps2 {
            compare.append(String(format: "The camera's own roll measure on these putts: stimp %.1f", GreenSpeed.stimpFt(rollingResistanceMps2: a)))
        }
        return PutterCheckModel(putterName: p.name, rows: Array(rows), awaiting: c.awaiting != nil, message: c.message,
                                matLine: mat, compareLines: compare, learnedLine: Self.putterNote(p))
    }
}

/// The putter check screen.
struct PutterCheckView: View {
    let m: PutterCheckModel
    @ObservedObject var play: PlayController
    @FocusState private var focused: Bool

    private static let lime = CourseSelectView.lime

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.92)
                VStack(alignment: .leading, spacing: 22 * k) {
                    HStack(spacing: 18 * k) {
                        Label("Stats", systemImage: "chevron.left")
                            .font(TVFont.make(22 * k, .semibold))
                            .padding(.horizontal, 22 * k).padding(.vertical, 12 * k)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                            .tvTap { play.closePutterCheck() }
                        Text("PUTTER CHECK").font(TVFont.make(44 * k, .heavy)).tracking(3 * k)
                        Text(m.putterName).font(TVFont.make(36 * k, .bold)).foregroundColor(Self.lime)
                        Spacer()
                    }
                    Text("Putt on your mat. Tape from where the ball sat to the back of the stopped ball.")
                        .font(TVFont.make(26 * k, .medium)).opacity(0.8)
                    HStack(spacing: 20 * k) {
                        TextField("Where it stopped, e.g. 47 1/4", text: Binding(get: { play.putterCheck?.text ?? "" },
                                                                             set: { play.putterCheck?.text = $0 }))
                            .textFieldStyle(.plain)
                            .font(TVFont.make(44 * k, .semibold))
                            .padding(.horizontal, 24 * k).padding(.vertical, 12 * k)
                            .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.white.opacity(0.12)))
                            .overlay(RoundedRectangle(cornerRadius: 14 * k).stroke(m.awaiting ? Self.lime : Color.white.opacity(0.2), lineWidth: 3 * k))
                            .frame(width: 700 * k)
                            .focused($focused)
                            .onSubmit { play.commitTape() }
                            .tvClickArea()
                        button("Save", filled: true, k) { play.commitTape() }
                        button("Undo last", filled: false, k) { play.undoTape() }
                        button("Clear all", filled: false, k) { play.clearTape() }
                    }
                    if let msg = m.message {
                        Text(msg).font(TVFont.make(28 * k, .semibold)).foregroundColor(Self.lime)
                    }
                    table(k)
                    VStack(alignment: .leading, spacing: 8 * k) {
                        Text(m.matLine).font(TVFont.make(28 * k, .bold))
                        ForEach(m.compareLines.indices, id: \.self) { i in
                            Text(m.compareLines[i]).font(TVFont.make(24 * k, .medium)).opacity(0.85)
                        }
                        Text(m.learnedLine).font(TVFont.make(20 * k, .medium)).opacity(0.6)
                    }
                    Spacer(minLength: 0)
                    Text("Type the tape reading · Return = save · Esc = back to Stats")
                        .font(TVFont.make(20 * k, .medium)).opacity(0.6)
                }
                .padding(.horizontal, 50 * k).padding(.vertical, 36 * k)
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true } }
        }
    }

    private func button(_ title: String, filled: Bool, _ k: CGFloat, _ action: @escaping () -> Void) -> some View {
        Text(title)
            .font(TVFont.make(26 * k, .semibold))
            .foregroundColor(filled ? .black : .white)
            .padding(.horizontal, 30 * k).padding(.vertical, 14 * k)
            .background(Capsule().fill(filled ? Self.lime : Color.white.opacity(0.14)))
            .tvTap(action)
    }

    private func table(_ k: CGFloat) -> some View {
        let widths: [CGFloat] = [90, 200, 260, 260, 160]
        let titles = ["PUTT", "SPEED", "CAMERA SAYS", "TAPE", "MISS"]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(titles.indices, id: \.self) { i in
                    Text(titles[i]).font(TVFont.make(16 * k, .heavy)).opacity(0.6)
                        .frame(width: widths[i] * k, alignment: i == 0 ? .leading : .trailing)
                }
            }
            .padding(.vertical, 8 * k)
            if m.rows.isEmpty {
                Text("No putts yet.").font(TVFont.make(26 * k, .medium)).opacity(0.6).padding(.vertical, 10 * k)
            }
            ForEach(m.rows.indices, id: \.self) { r in
                let row = m.rows[r]
                let cells = ["#\(row.number)", row.speed, row.predicted, row.tape, row.miss]
                HStack(spacing: 0) {
                    ForEach(cells.indices, id: \.self) { i in
                        Text(cells[i]).font(TVFont.make(28 * k, .semibold)).monospacedDigit()
                            .frame(width: widths[i] * k, alignment: i == 0 ? .leading : .trailing)
                    }
                }
                .padding(.vertical, 6 * k)
                .background(r % 2 == 0 ? Color.white.opacity(0.05) : Color.clear)
            }
        }
    }
}
