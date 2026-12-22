import XCTest
@testable import PuttCore

final class PuttExportTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    private let t0 = Date(timeIntervalSince1970: 1_766_400_000)  // Dec 22 2025 04:40 CST

    private func putt(_ dt: Double, mode: String = "round", hole: Int? = 1) -> PuttRecord {
        PuttRecord(time: t0.addingTimeInterval(dt), mode: mode, hole: hole, stimpFt: 10, distanceToHoleM: 3,
                   launchSpeedMps: 2, rollOutSpeedMps: 1.4, startLineRad: 0, holed: false, rolledM: 2.8, leaveM: 0.3)
    }

    private func round(_ start: Double, _ end: Double, course: String) -> RoundRecord {
        RoundRecord(playerID: UUID(), startedAt: t0.addingTimeInterval(start), updatedAt: t0.addingTimeInterval(end),
                    course: course, stimpFt: 10, gimmeFt: 2,
                    holes: [Scorecard.Hole(number: 1, par: 2, distanceM: 3, strokes: 2)],
                    finished: false, summary: nil)
    }

    func testDaysNewestFirstAndPuttsOnADay() {
        let rs = [putt(0, mode: "drill"), putt(60), putt(86_400 * 2), putt(86_400 * 2 + 30)]
        let days = PuttExport.days(rs, calendar: cal)
        XCTAssertEqual(days.count, 2)
        XCTAssertGreaterThan(days[0], days[1])
        XCTAssertEqual(PuttExport.records(rs, onDay: days[0], calendar: cal).count, 2)
        XCTAssertEqual(PuttExport.records(rs, onDay: days[1], calendar: cal).count, 2)
    }

    func testARoundsPuttsStopAtTheNextRound() {
        let a = round(0, 600, course: "Ridge"), b = round(620, 1200, course: "Texas Star")
        // 610 is a's last putt, logged just after its last save; 630 is b's.
        let rs = [putt(-10), putt(5), putt(300), putt(610), putt(630), putt(700, mode: "drill"), putt(1190)]
        XCTAssertEqual(PuttExport.records(rs, in: a, among: [a, b]).map(\.time), [5, 300, 610].map { t0.addingTimeInterval($0) })
        XCTAssertEqual(PuttExport.records(rs, in: b, among: [a, b]).map(\.time), [630, 1190].map { t0.addingTimeInterval($0) })
    }

    func testCSVHasACourseColumnForRoundPutts() {
        let a = round(0, 600, course: "Texas Star")
        let csv = PuttExport.csv([putt(700, mode: "drill"), putt(30)], rounds: [a])
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], PuttRecord.csvHeader + ",course")
        XCTAssertTrue(lines[1].hasSuffix(",Texas Star"), "oldest first")
        XCTAssertTrue(lines[2].hasSuffix(","))
        XCTAssertEqual(lines[1].split(separator: ",", omittingEmptySubsequences: false).count,
                       lines[0].split(separator: ",").count)
    }

    func testOnlyRoundsWithACardAreOffered() {
        let legacy = RoundRecord(playerID: UUID(), startedAt: t0, updatedAt: t0, course: "Old", stimpFt: 0, gimmeFt: 0,
                                 holes: [], finished: true, summary: nil)
        let a = round(0, 600, course: "Ridge"), b = round(1000, 1600, course: "Hollow")
        XCTAssertEqual(PuttExport.exportableRounds([legacy, a, b]).map(\.course), ["Hollow", "Ridge"])
    }

    func testFileNames() {
        XCTAssertEqual(PuttExport.fileName("Tyler: Ridge 12/21"), "Tyler- Ridge 12-21")
    }
}
