import Foundation

/// CSV export from the Stats screen (owner, Dec 22 2026: "all time putts, by date, and by round").
/// The columns are a session file's (`PuttRecord.csvHeader`) plus the course of round putts.
/// Mulligans stay in, marked in their column, as in the session files.
public enum PuttExport {
    /// Days with putts, newest first (each the start of its day in `calendar`).
    public static func days(_ records: [PuttRecord], calendar: Calendar) -> [Date] {
        Set(records.map { calendar.startOfDay(for: $0.time) }).sorted(by: >)
    }

    public static func records(_ records: [PuttRecord], onDay day: Date, calendar: Calendar) -> [PuttRecord] {
        records.filter { calendar.isDate($0.time, inSameDayAs: day) }
    }

    /// Rounds that can be exported (they have a card and their start time), newest first.
    public static func exportableRounds(_ rounds: [RoundRecord]) -> [RoundRecord] {
        rounds.filter { !$0.holes.isEmpty && $0.holesPlayed > 0 }.sorted { $0.startedAt > $1.startedAt }
    }

    /// How long after a round's last save its last putt can be logged (the putt is written just
    /// after the round).
    public static let roundSlackSec = 60.0

    /// A round's putts: round putts from its start to its last save, and before the next round began.
    public static func records(_ records: [PuttRecord], in round: RoundRecord, among rounds: [RoundRecord]) -> [PuttRecord] {
        let next = rounds.map(\.startedAt).filter { $0 > round.startedAt }.min()
        let end = min(round.updatedAt.addingTimeInterval(roundSlackSec), next ?? .distantFuture)
        return records.filter { $0.mode == "round" && $0.time >= round.startedAt && $0.time < end }
    }

    public static let header = PuttRecord.csvHeader + ",course"

    /// The CSV: one line a putt, oldest first; `course` filled in for putts in one of `rounds`.
    public static func csv(_ records: [PuttRecord], rounds: [RoundRecord]) -> String {
        let real = rounds.filter { !$0.holes.isEmpty }
        var courseAt: [Int: String] = [:]
        let sorted = records.enumerated().sorted { $0.element.time < $1.element.time }
        for r in real {
            let mine = Set(Self.records(records, in: r, among: real).map(\.time))
            for (i, p) in sorted where mine.contains(p.time) { courseAt[i] = r.course }
        }
        let lines = sorted.map { i, p in p.csvLine + "," + PuttRecord.csvField(courseAt[i] ?? "") }
        return ([header] + lines).joined(separator: "\n") + "\n"
    }

    /// A file name without characters Finder or a spreadsheet would trip on.
    public static func fileName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        return s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
    }
}
