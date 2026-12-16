import XCTest
@testable import PuttCore

final class ScorecardTests: XCTestCase {
    func testMarks() {
        XCTAssertEqual(Scorecard.Mark(strokes: 1, par: 3), .eagleOrBetter)
        XCTAssertEqual(Scorecard.Mark(strokes: 1, par: 2), .birdie)
        XCTAssertEqual(Scorecard.Mark(strokes: 2, par: 2), .par)
        XCTAssertEqual(Scorecard.Mark(strokes: 3, par: 2), .bogey)
        XCTAssertEqual(Scorecard.Mark(strokes: 4, par: 2), .doubleOrWorse)
    }

    func testTotalsCountOnlyFinishedHoles() {
        var holes = (1...18).map { Scorecard.Hole(number: $0, par: $0 == 4 ? 3 : 2, distanceM: Double($0)) }
        holes[0].strokes = 1
        holes[1].strokes = 3
        holes[3].strokes = 3
        holes[9].strokes = 2
        let c = Scorecard(holes: holes, currentHole: 11)
        XCTAssertEqual(c.front.par, 19)
        XCTAssertEqual(c.front.strokes, 7)
        XCTAssertEqual(c.front.played, 3)
        XCTAssertEqual(c.front.toPar, 0)
        XCTAssertEqual(c.front.distanceM, 45, accuracy: 1e-12)
        XCTAssertEqual(c.back.par, 18)
        XCTAssertEqual(c.back.strokes, 2)
        XCTAssertEqual(c.back.toPar, 0)
        XCTAssertEqual(c.total.par, 37)
        XCTAssertEqual(c.total.strokes, 9)
        XCTAssertEqual(c.total.played, 4)
        XCTAssertNil(Scorecard(holes: Array(holes.prefix(9)), currentHole: 1).back.strokes)
    }

    func testFromARoundMarksPickUps() {
        let course = Course.generated(seed: 9, holes: 2)
        var r = Round(course: course)
        r.maxStrokes = 3
        for _ in 0..<3 { r.play(rollOutSpeedMps: 0.05, launchSpeedMps: 0.07, startLineRad: 0) }
        let d = course.firstPuttDistancesM()
        let c = Scorecard(round: r, distancesM: d)
        XCTAssertEqual(c.holes.count, 2)
        XCTAssertEqual(c.holes[0].strokes, 3)
        XCTAssertTrue(c.holes[0].pickedUp)
        XCTAssertFalse(c.holes[0].gimme)
        XCTAssertNil(c.holes[1].strokes)
        XCTAssertEqual(c.holes[0].distanceM, (r.cup - course.holes[0].start).length, accuracy: 1e-9)
        XCTAssertEqual(c.currentHole, 1)
    }

    func testGimmeIsMarked() {
        let course = Course.generated(seed: 5, holes: 1)
        var r = Round(course: course)
        r.gimmeM = 100  // anything that stays on the green is a gimme
        let p = r.play(rollOutSpeedMps: 0.3, launchSpeedMps: 0.4, startLineRad: 0)!
        XCTAssertTrue(p.gimme || p.holed)
        let c = Scorecard(round: r, distancesM: course.firstPuttDistancesM())
        XCTAssertEqual(c.holes[0].gimme, p.gimme)
        XCTAssertFalse(c.holes[0].pickedUp)
    }
}
