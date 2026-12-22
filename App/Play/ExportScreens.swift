import AppKit
import PuttCore
import SwiftUI

/// The Stats screen's CSV export (owner, Dec 22 2026): every putt, one day's, or one round's, for
/// the highlighted player, saved to Downloads/Putt In Work and shown in Finder.
struct ExportPicker {
    enum Kind: Int, CaseIterable { case all, day, round }
    var kind: Kind = .all
    var dayIndex = 0
    var roundIndex = 0
    /// After saving: where it went, or what went wrong.
    var result: String?
}

/// What the export box shows.
struct ExportScreenModel {
    var player: String
    var kind: ExportPicker.Kind
    /// Each choice's line: "All putts · 412", "Dec 21, 2026 · 38 putts", "Ridge · Dec 21, 3:40 PM · +2 thru 18 · 31 putts".
    var allLine: String
    var dayLine: String?
    var roundLine: String?
    var result: String?
    var loading: Bool
}

extension PlayController {
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()
    private static let roundFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        return f
    }()
    private static let fileDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let fileTime: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return f
    }()

    private var exportPlayer: Player? {
        roster.players.indices.contains(profileIndex) ? roster.players[profileIndex] : nil
    }
    private var exportData: PlayerData? { exportPlayer.flatMap { profileData[$0.id] } }
    private var exportDays: [Date] { exportData.map { PuttExport.days($0.putts, calendar: .current) } ?? [] }
    private var exportRounds: [RoundRecord] { exportData.map { PuttExport.exportableRounds($0.history.rounds) } ?? [] }

    /// X or the Export button on Stats.
    func openExport() {
        guard profileOpen, exportPlayer != nil else { return }
        exportPicker = ExportPicker()
    }

    func closeExport() { exportPicker = nil }

    /// ↑/↓: all, a day, a round.
    func exportMoveKind(by d: Int) {
        guard var p = exportPicker else { return }
        let n = ExportPicker.Kind.allCases.count
        p.kind = ExportPicker.Kind(rawValue: (p.kind.rawValue + d + n) % n) ?? .all
        p.result = nil
        exportPicker = p
    }

    /// ←/→: an older or newer day or round (lists are newest first, so → goes older).
    func exportStep(older: Bool) {
        guard var p = exportPicker else { return }
        switch p.kind {
        case .all: return
        case .day:
            let n = exportDays.count
            guard n > 0 else { return }
            p.dayIndex = (p.dayIndex + (older ? 1 : n - 1)) % n
        case .round:
            let n = exportRounds.count
            guard n > 0 else { return }
            p.roundIndex = (p.roundIndex + (older ? 1 : n - 1)) % n
        }
        p.result = nil
        exportPicker = p
    }

    func pickExportKind(_ k: ExportPicker.Kind) {
        guard var p = exportPicker else { return }
        if p.kind == k { commitExport(); return }
        p.kind = k
        p.result = nil
        exportPicker = p
    }

    /// Return: write the CSV and show it in Finder.
    func commitExport() {
        guard var p = exportPicker, let player = exportPlayer, let data = exportData else { return }
        let rounds = data.history.rounds
        let putts: [PuttRecord]
        let what: String
        switch p.kind {
        case .all:
            putts = data.putts
            what = "all putts"
        case .day:
            let days = exportDays
            guard days.indices.contains(p.dayIndex) else { p.result = "No putts saved yet."; exportPicker = p; return }
            putts = PuttExport.records(data.putts, onDay: days[p.dayIndex], calendar: .current)
            what = Self.fileDay.string(from: days[p.dayIndex])
        case .round:
            let rs = exportRounds
            guard rs.indices.contains(p.roundIndex) else { p.result = "No rounds saved yet."; exportPicker = p; return }
            let r = rs[p.roundIndex]
            putts = PuttExport.records(data.putts, in: r, among: rounds)
            what = r.course + " " + Self.fileTime.string(from: r.startedAt)
        }
        guard !putts.isEmpty else { p.result = "No putts to export there."; exportPicker = p; return }
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Putt In Work", isDirectory: true)
        let url = dir.appendingPathComponent(PuttExport.fileName("\(player.name) \(what)") + ".csv")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try PuttExport.csv(putts, rounds: rounds).write(to: url, atomically: true, encoding: .utf8)
            p.result = "Saved \(putts.count) putts to Downloads › Putt In Work › \(url.lastPathComponent)"
            tvLog("exported \(putts.count) putts to \(url.path)")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            p.result = "Couldn't save: \(error.localizedDescription)"
        }
        exportPicker = p
    }

    var exportScreen: ExportScreenModel? {
        guard let p = exportPicker, let player = exportPlayer else { return nil }
        guard let data = exportData else {
            return ExportScreenModel(player: player.name, kind: p.kind, allLine: "All putts", dayLine: nil, roundLine: nil,
                                     result: nil, loading: true)
        }
        let days = exportDays, rounds = exportRounds
        let dayLine: String? = days.indices.contains(p.dayIndex).then {
            let d = days[p.dayIndex]
            let n = PuttExport.records(data.putts, onDay: d, calendar: .current).count
            return "\(Self.dayFormat.string(from: d)) · \(n) putt\(n == 1 ? "" : "s")"
        }
        let roundLine: String? = rounds.indices.contains(p.roundIndex).then {
            let r = rounds[p.roundIndex]
            let n = PuttExport.records(data.putts, in: r, among: data.history.rounds).count
            let score = r.finished ? ScorecardView.toParText(r.toPar) : "\(ScorecardView.toParText(r.toPar)) thru \(r.holesPlayed)"
            return "\(r.course) · \(Self.roundFormat.string(from: r.startedAt)) · \(score) · \(n) putts"
        }
        return ExportScreenModel(player: player.name, kind: p.kind, allLine: "All putts · \(data.putts.count)",
                                 dayLine: dayLine, roundLine: roundLine, result: p.result, loading: false)
    }
}

private extension Bool {
    func then<T>(_ f: () -> T) -> T? { self ? f() : nil }
}

/// The export box over the Stats screen. ↑/↓ choose · ←/→ date or round · Return save · Esc close.
struct ExportView: View {
    let m: ExportScreenModel
    /// nil in the CI snapshot (shown, not clickable).
    var play: PlayController?

    private func tap(_ f: @escaping (PlayController) -> Void) -> (() -> Void)? {
        guard let p = play else { return nil }
        return { f(p) }
    }

    var body: some View {
        GeometryReader { geo in
            let k: CGFloat = max(0.45, geo.size.height / 1080)
            ZStack {
                Color.black.opacity(0.75)
                VStack(alignment: .leading, spacing: 22 * k) {
                    Text("Export to CSV").font(TVFont.make(60 * k, .heavy))
                    Text(m.player + "'s putts, every number the Stats screen uses, one line a putt")
                        .font(TVFont.make(26 * k, .medium)).opacity(0.8)
                    if m.loading {
                        Text("Loading…").font(TVFont.make(30 * k, .semibold)).opacity(0.7)
                    } else {
                        choice(.all, "All time", m.allLine, k)
                        choice(.day, "One date", m.dayLine ?? "No putts saved yet", k)
                        choice(.round, "One round", m.roundLine ?? "No rounds saved yet", k)
                    }
                    if let r = m.result {
                        Text(r).font(TVFont.make(24 * k, .semibold)).foregroundColor(CourseSelectView.lime)
                    }
                    Text("↑/↓ choose · ←/→ date or round · Return = save · Esc = close")
                        .font(TVFont.make(22 * k, .medium)).opacity(0.6)
                }
                .padding(.horizontal, 60 * k).padding(.vertical, 46 * k)
                .frame(width: 1400 * k, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 28 * k).fill(Color(white: 0.06).opacity(0.97)))
                .overlay(RoundedRectangle(cornerRadius: 28 * k).stroke(Color.white.opacity(0.16), lineWidth: 1.5 * k))
            }
            .foregroundColor(.white)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func choice(_ kind: ExportPicker.Kind, _ title: String, _ detail: String, _ k: CGFloat) -> some View {
        let on = m.kind == kind
        return HStack(spacing: 18 * k) {
            Text(title).font(TVFont.make(30 * k, .bold)).frame(width: 190 * k, alignment: .leading)
            if kind != .all, on {
                Image(systemName: "chevron.left").font(TVFont.make(24 * k, .bold)).opacity(0.7)
                    .tvTap(tap { $0.exportStep(older: false) })
            }
            Text(detail).font(TVFont.make(28 * k, .medium)).lineLimit(1)
            if kind != .all, on {
                Image(systemName: "chevron.right").font(TVFont.make(24 * k, .bold)).opacity(0.7)
                    .tvTap(tap { $0.exportStep(older: true) })
            }
            Spacer(minLength: 0)
            if on { Text("Save ⏎").font(TVFont.make(24 * k, .semibold)).foregroundColor(.black)
                .padding(.horizontal, 20 * k).padding(.vertical, 8 * k)
                .background(Capsule().fill(CourseSelectView.lime)) }
        }
        .padding(.horizontal, 24 * k).padding(.vertical, 16 * k)
        .foregroundColor(.white)
        .background(RoundedRectangle(cornerRadius: 16 * k).fill(Color.white.opacity(on ? 0.16 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16 * k).stroke(on ? CourseSelectView.lime : Color.clear, lineWidth: 2 * k))
        .tvTap(tap { $0.pickExportKind(kind) })
    }
}
