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
