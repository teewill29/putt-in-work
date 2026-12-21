import Foundation
import XCTest
@testable import PuttCore

final class PlayerRosterTests: XCTestCase {
    func testAddRenameRemoveSelect() throws {
        var roster = PlayerRoster(first: Player(name: "Player 1"))
        let brother = try roster.add(name: "  Brother   Name ").get()
        XCTAssertEqual(brother.name, "Brother Name")
        XCTAssertEqual(roster.players.count, 2)
        XCTAssertEqual(roster.current.name, "Player 1")
        roster.select(brother.id)
        XCTAssertEqual(roster.current.id, brother.id)
        // Names: not empty, short enough for the badge, no duplicates (any case).
        XCTAssertThrowsError(try roster.add(name: "   ").get())
        XCTAssertThrowsError(try roster.add(name: "player 1").get())
        XCTAssertThrowsError(try roster.add(name: String(repeating: "x", count: PlayerRoster.maxNameLength + 1)).get())
        XCTAssertEqual(try roster.rename(brother.id, to: "Bro").get().name, "Bro")
        XCTAssertNoThrow(try roster.rename(brother.id, to: "BRO").get())  // his own name in another case
        // Removing the one playing hands over to someone left; the last can't go.
        try roster.remove(brother.id).get()
        XCTAssertEqual(roster.current.name, "Player 1")
        XCTAssertThrowsError(try roster.remove(roster.current.id).get())
        roster.select(UUID())
        XCTAssertEqual(roster.current.name, "Player 1")
        let back = try JSONDecoder().decode(PlayerRoster.self, from: JSONEncoder().encode(roster))
        XCTAssertEqual(back, roster)
    }
}

final class PlayerHistoryTests: XCTestCase {
    private func playHoles(_ r: inout Round, _ n: Int) {
        for i in 0..<n {
            while !r.holeDone {
                let v = FlatRoll(stimpFt: r.green.stimpFt).launchSpeedMps(forDistanceM: r.distanceToCupM * 0.9)
                r.play(rollOutSpeedMps: v, launchSpeedMps: v, startLineRad: 0)
            }
            if i < n - 1 { r.nextHole() }
        }
    }

    func testRoundRecordFollowsTheRoundAndRoundTrips() throws {
        var r = Round(course: Course.generated(seed: 51, holes: 3))
        let id = UUID(), player = UUID(), start = Date(timeIntervalSince1970: 1_800_000_000)
        let empty = RoundRecord(round: r, distancesM: [3, 4, 5], id: id, playerID: player, startedAt: start)
        XCTAssertEqual(empty.holesPlayed, 0)
        XCTAssertNil(empty.summary)
        XCTAssertFalse(empty.finished)
        playHoles(&r, 2)
        let half = RoundRecord(round: r, distancesM: [3, 4, 5], id: id, playerID: player, startedAt: start)
        XCTAssertEqual(half.holesPlayed, 2)
        XCTAssertFalse(half.finished)
        XCTAssertEqual(half.strokes, r.strokes.reduce(0, +))
        XCTAssertEqual(half.toPar, r.toPar)
        XCTAssertEqual(half.holes.count, 3)
        XCTAssertNil(half.holes[2].strokes)
        r.nextHole()
        playHoles(&r, 1)
        let done = RoundRecord(round: r, distancesM: [3, 4, 5], id: id, playerID: player, startedAt: start)
        XCTAssertTrue(done.finished)
        XCTAssertEqual(done.summary?.holes, 3)
        let back = try JSONDecoder().decode(RoundRecord.self, from: JSONEncoder().encode(done))
        XCTAssertEqual(back, done)
    }

    private func record(_ day: Int, course: String = "Ridge", strokes: [Int], finished: Bool = true) -> RoundRecord {
        let holes = strokes.enumerated().map { i, s in
            Scorecard.Hole(number: i + 1, par: 2, distanceM: 5, strokes: s, gimme: false, pickedUp: false)
        }
        return RoundRecord(playerID: UUID(), startedAt: Date(timeIntervalSince1970: Double(day) * 86_400),
                           updatedAt: Date(timeIntervalSince1970: Double(day) * 86_400), course: course, stimpFt: 10,
                           gimmeFt: 2, holes: holes, finished: finished, summary: nil)
    }

    func testAveragesTrendAndBest() {
        let rounds = [record(3, strokes: [2, 3]), record(1, strokes: [3, 3]), record(2, course: "Hollow", strokes: [2, 2]),
                      record(4, strokes: [3], finished: false), record(5, strokes: [nil].compactMap { $0 }, finished: false)]
        let h = PlayerHistory(rounds: rounds, recentCount: 2)
        // The round with no finished hole doesn't count; the half round counts holes, not rounds.
        XCTAssertEqual(h.rounds.count, 4)
        XCTAssertEqual(h.roundsFinished, 3)
        XCTAssertEqual(h.holesPlayed, 7)
        XCTAssertEqual(h.rounds.first?.startedAt, Date(timeIntervalSince1970: 86_400))
        XCTAssertEqual(h.averageToPar(h.finished)!, (2.0 + 0 + 1) / 3, accuracy: 1e-12)
        XCTAssertEqual(h.recent.map(\.toPar), [0, 1])
        XCTAssertEqual(h.puttsPerHole(h.rounds)!, 18.0 / 7, accuracy: 1e-12)
        let best = h.bestByCourse
        XCTAssertEqual(best.map(\.course), ["Hollow", "Ridge"])
        XCTAssertEqual(best[1].round.toPar, 1)
        XCTAssertEqual(h.trend(last: 2).map(\.toPar), [0, 1])
    }

    func testSummaryOnlyRecordsFromBeforePlayers() {
        var r = Round(course: Course.generated(seed: 52, holes: 2))
        playHoles(&r, 2)
        let s = RoundSummary(round: r)
        let old = RoundRecord(playerID: UUID(), startedAt: Date(), updatedAt: Date(), course: "Ridge", stimpFt: 10, gimmeFt: 2,
                              holes: [], finished: true, summary: s)
        XCTAssertEqual(old.holesPlayed, 2)
        XCTAssertEqual(old.strokes, s.strokes)
        XCTAssertEqual(old.toPar, s.strokes - s.par)
        let h = PlayerHistory(rounds: [old, old])
        XCTAssertEqual(h.bands(h.finished).reduce(0) { $0 + $1.attempts }, 2 * r.putts.count)
        XCTAssertEqual(h.strokesGainedPer18(h.finished)!, s.strokesGained * 9, accuracy: 1e-9)
    }
}

final class PuttStatsTests: XCTestCase {
    private func putt(ft: Double, mode: String = "round", holed: Bool = false, longIn: Double = 0, leftIn: Double = 0,
                      startDeg: Double = 0, riseIn: Double = 0, day: Double = 0) -> PuttRecord {
        let long = Units.meters(fromInches: longIn), left = Units.meters(fromInches: leftIn)
        let d = Units.meters(fromFeet: ft)
        return PuttRecord(time: Date(timeIntervalSince1970: day * 86_400), mode: mode, stimpFt: 10, distanceToHoleM: d,
                          riseM: Units.meters(fromInches: riseIn), launchSpeedMps: 2, rollOutSpeedMps: 1.5,
                          startLineRad: startDeg * .pi / 180, holed: holed, rolledM: d + long,
                          longM: holed ? 0 : long, leftM: holed ? 0 : left,
                          leaveM: holed ? 0 : (long * long + left * left).squareRoot())
    }

    func testBandsLeavesAndStartLine() {
        let records = [
            putt(ft: 12, longIn: 18, leftIn: 0, startDeg: 1),     // 18 in long
            putt(ft: 14, longIn: -30, leftIn: 6, startDeg: -1),   // 30 in short, left
            putt(ft: 11, holed: true, startDeg: 0),
            putt(ft: 22, longIn: 40, leftIn: -8, riseIn: 4),
            putt(ft: 4, holed: true, riseIn: -3),
            putt(ft: 75, longIn: -60),
        ]
        let s = PuttStats(records: records)
        XCTAssertEqual(s.bands.map(\.label), ["0–3 ft", "3–6 ft", "6–10 ft", "10–15 ft", "15–20 ft", "20–25 ft",
                                              "25–30 ft", "30–40 ft", "40–60 ft", "60+ ft"])
        let ten = s.bands[3]
        XCTAssertEqual(ten.putts, 3)
        XCTAssertEqual(ten.makes, 1)
        XCTAssertEqual(ten.misses, 2)
        XCTAssertEqual(ten.makeRate!, 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(Units.inches(fromMeters: ten.averageLongM!), -6, accuracy: 1e-9)
        XCTAssertEqual(ten.shortRate!, 0.5, accuracy: 1e-12)
        XCTAssertEqual(ten.leftRate!, 0.5, accuracy: 1e-12)
        let leaves = [18.0, (900.0 + 36).squareRoot()]
        XCTAssertEqual(Units.inches(fromMeters: ten.averageLeaveM!), leaves.reduce(0, +) / 2, accuracy: 1e-9)
        // Inside 3 ft: the make and both misses (18 in and 30.6 in).
        XCTAssertEqual(ten.insideThreeFt, 3)
        XCTAssertEqual(ten.averageStartRad!, 0, accuracy: 1e-12)
        XCTAssertEqual(ten.startSpreadRad! * 180 / .pi, 1, accuracy: 1e-9)  // −1, 0, 1
        XCTAssertEqual(s.bands[9].putts, 1)
        XCTAssertEqual(s.total.putts, 6)
        XCTAssertEqual(s.uphill.putts, 1)
        XCTAssertEqual(s.downhill.putts, 1)
        XCTAssertEqual(s.level.putts, 4)
        // Strokes gained adds up over the bands.
        XCTAssertEqual(s.bands.reduce(0) { $0 + $1.strokesGained }, s.total.strokesGained, accuracy: 1e-12)
        // Holed from 4 ft: expected 1.13 − 0 − 1.
        XCTAssertEqual(s.bands[1].strokesGained, 0.13, accuracy: 1e-9)
    }

    func testSourceAndPeriodFilters() {
        let records = [putt(ft: 10, mode: "round", day: 1), putt(ft: 10, mode: "drill", day: 2),
                       putt(ft: 10, mode: "ladder", day: 9), putt(ft: 10, mode: "round", day: 10)]
        XCTAssertEqual(PuttStats(records: records).total.putts, 4)
        XCTAssertEqual(PuttStats(records: records, source: .rounds).total.putts, 2)
        XCTAssertEqual(PuttStats(records: records, source: .practice).total.putts, 2)
        XCTAssertEqual(PuttStats(records: records, since: Date(timeIntervalSince1970: 5 * 86_400)).total.putts, 2)
        XCTAssertNil(PuttStats(records: []).total.makeRate)
    }

    func testMulligansAreKeptButNotCounted() throws {
        var misread = putt(ft: 10, mode: "round", longIn: 200, day: 3)
        misread.mulligan = true
        let records = [putt(ft: 10, mode: "round", day: 1), misread, putt(ft: 10, mode: "round", holed: true, day: 3)]
        XCTAssertEqual(PuttStats(records: records).total.putts, 2)
        // Still in the session file and the CSV, flagged.
        let back = try JSONDecoder().decode([PuttRecord].self, from: JSONEncoder().encode(records))
        XCTAssertEqual(back.map { $0.mulligan == true }, [false, true, false])
        let lines = PuttRecord.csv(records).split(separator: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].hasSuffix(",mulligan,putter"))
        // The mulligan column, then the putter (empty here).
        XCTAssertTrue(lines[2].hasSuffix(",1,"))
        XCTAssertFalse(lines[1].hasSuffix(",1,"))
    }
}
