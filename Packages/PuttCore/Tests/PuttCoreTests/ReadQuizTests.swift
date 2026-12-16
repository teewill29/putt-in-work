import XCTest
@testable import PuttCore

final class ReadQuizTests: XCTestCase {
    func testAimOffsetSignAndSize() {
        let ball = Vec2.zero, cup = Vec2(5, 0)
        XCTAssertEqual(ReadQuiz.aimOffsetM(ball: ball, cup: cup, aimPoint: cup), 0, accuracy: 1e-12)
        XCTAssertEqual(ReadQuiz.aimOffsetM(ball: ball, cup: cup, aimPoint: Vec2(5, 0.1)), 0.1, accuracy: 1e-9)
        // An aim point nearer than the cup still reads as the offset at the cup's distance.
        XCTAssertEqual(ReadQuiz.aimOffsetM(ball: ball, cup: cup, aimPoint: Vec2(2.5, -0.05)), -0.1, accuracy: 1e-9)
    }

    func testErrorsSplitIntoReadAndStroke() throws {
        let read = PuttRead(directionRad: 0.02, startLineRad: 0.02, aimOffsetM: 0.1, launchSpeedMps: 1.5, feelM: 6,
                            distanceM: 5, riseM: 0.05, pastM: 0.3)
        let green = GreenGenerator.make(seed: 1)
        let putt = ReadQuiz.Putt(green: green, ball: .zero, cup: Vec2(5, 0), read: read, label: "t")
        var q = ReadQuiz()
        q.record(.init(putt: putt, feelM: 5.5, aimM: 0.15, strokeFeelM: 5.8, holed: false))
        q.record(.init(putt: putt, feelM: 6.5, aimM: 0.1))
        let a = q.answers[0]
        XCTAssertEqual(a.feelErrorM, -0.5, accuracy: 1e-12)
        XCTAssertEqual(a.aimErrorM, 0.05, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(a.strokeErrorM), 0.3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(q.meanAbsFeelErrorM), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(q.meanFeelErrorM), 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(q.meanAbsStrokeErrorM), 0.3, accuracy: 1e-12)
        XCTAssertNil(q.answers[1].strokeErrorM)
    }

    func testPickedReadsAreSolvedAndInTheBand() throws {
        let course = Course.generated(seed: 13, holes: 3)
        var rng = SplitMix64(seed: 5)
        for _ in 0..<3 {
            let p = try XCTUnwrap(ReadQuiz.pick(from: [course], stimpFt: 11, rng: &rng))
            XCTAssertEqual(p.green.stimpFt, 11)
            let ft = Units.feet(fromMeters: p.read.distanceM)
            XCTAssertGreaterThanOrEqual(ft, 5.9)
            XCTAssertLessThanOrEqual(ft, 35.1)
            let roll = RollSimulator().simulate(on: p.green, from: p.ball, launchSpeedMps: p.read.launchSpeedMps,
                                                directionRad: p.read.directionRad, cup: p.cup)
            XCTAssertEqual(roll.outcome, .holed)
        }
    }
}
