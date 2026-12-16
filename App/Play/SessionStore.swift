import AppKit
import Foundation
import PuttCore

/// Saves every putt played on the TV (SPEC.md Phase 2: session saving and CSV export).
/// One JSON file and one CSV per session, rewritten after each putt, in
/// Application Support/…/Sessions.
@MainActor
final class SessionStore {
    static var folder: URL { CalibrationStore.directory.appendingPathComponent("Sessions", isDirectory: true) }

    private(set) var records: [PuttRecord] = []
    private let baseName: String
    private(set) var lastError: String?

    init(start: Date = Date()) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        baseName = f.string(from: start)
    }

    func add(_ r: PuttRecord) {
        records.append(r)
        write()
    }

    private func write() {
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            try enc.encode(records).write(to: Self.folder.appendingPathComponent(baseName + ".json"), options: .atomic)
            try PuttRecord.csv(records).write(to: Self.folder.appendingPathComponent(baseName + ".csv"), atomically: true,
                                              encoding: .utf8)
            lastError = nil
        } catch {
            lastError = "Couldn't save the session: \(error.localizedDescription)"
        }
    }

    // MARK: Read trainer

    struct ReadEntry: Codable {
        var date: Date
        var putt: String
        var answer: ReadQuiz.Answer
    }
    private(set) var reads: [ReadEntry] = []

    /// Every read (and putt, if he putted it) in "<session> reads.json" and ".csv".
    func addRead(_ a: ReadQuiz.Answer, label: String) {
        reads.append(ReadEntry(date: Date(), putt: label, answer: a))
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            try enc.encode(reads).write(to: Self.folder.appendingPathComponent(baseName + " reads.json"), options: .atomic)
            let iso = ISO8601DateFormatter()
            func ft(_ m: Double?) -> String { m.map { String(format: "%.2f", Units.feet(fromMeters: $0)) } ?? "" }
            func inch(_ m: Double?) -> String { m.map { String(format: "%.1f", Units.inches(fromMeters: $0)) } ?? "" }
            var lines = ["time,putt,distance_ft,rise_in,stimp_ft,right_feel_ft,your_feel_ft,feel_error_ft,right_aim_in_left,your_aim_in_left,aim_error_in,stroke_feel_ft,stroke_error_ft,holed"]
            for r in reads {
                let x = r.answer
                lines.append([iso.string(from: r.date), r.putt.replacingOccurrences(of: ",", with: " "), ft(x.distanceM), inch(x.riseM),
                              String(format: "%.1f", x.stimpFt), ft(x.rightFeelM), ft(x.feelM), ft(x.feelErrorM),
                              inch(x.rightAimM), inch(x.aimM), inch(x.aimErrorM), ft(x.strokeFeelM), ft(x.strokeErrorM),
                              x.holed.map { $0 ? "1" : "0" } ?? ""].joined(separator: ","))
            }
            try (lines.joined(separator: "\n") + "\n").write(to: Self.folder.appendingPathComponent(baseName + " reads.csv"),
                                                            atomically: true, encoding: .utf8)
            lastError = nil
        } catch {
            lastError = "Couldn't save the reads: \(error.localizedDescription)"
        }
    }

    /// The round's summary (strokes gained, 3-putts, make % by distance) next to its putts.
    func saveSummary(_ summary: RoundSummary, course: String) {
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let safe = course.replacingOccurrences(of: "/", with: "-")
            try enc.encode(summary).write(to: Self.folder.appendingPathComponent(baseName + " round " + safe + ".json"),
                                          options: .atomic)
        } catch {
            lastError = "Couldn't save the round summary: \(error.localizedDescription)"
        }
    }

    static func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
