import XCTest
@testable import PuttCore

final class ShotNumbersTests: XCTestCase {
    func testMeanSpread() {
        XCTAssertNil(MeanSpread([]))
        let s = MeanSpread([2, 4, 4, 4, 5, 5, 7, 9])!
        XCTAssertEqual(s.mean, 5, accuracy: 1e-12)
        XCTAssertEqual(s.spread, 2, accuracy: 1e-12)
        XCTAssertEqual(s.count, 8)
        XCTAssertEqual(MeanSpread([3])!.spread, 0)
    }

    func testGreenPuttSplitsLongAndLeft() {
        var r = Round(course: Course.generated(seed: 6, holes: 1))
        let from = r.ball, cup = r.cup
        let p = r.play(rollOutSpeedMps: 0.6, launchSpeedMps: 0.8, startLineRad: 0)!
        let n = ShotNumbers(green: p)
        XCTAssertFalse(n.holed)
        XCTAssertEqual(n.distanceM, (cup - from).length, accuracy: 1e-12)
        XCTAssertEqual(n.rolledM, (p.roll.finalPosition - from).length, accuracy: 1e-12)
        XCTAssertEqual((n.longM * n.longM + n.leftM * n.leftM).squareRoot(), n.leaveM, accuracy: 1e-9)
        XCTAssertLessThan(n.longM, 0, "0.6 m/s from this far is short")
        XCTAssertEqual(n.ballSpeedMps, 0.8)
    }

    func testSlopeMapOnAPlane() {
        // 2 % up toward +x, cup straight up the slope from the ball.
        let lo = Vec2(-6, -6), hi = Vec2(6, 6)
        var outline: [Vec2] = []
        for k in 0..<36 { outline.append(Vec2.unit(angleRad: Double(k) / 36 * 2 * Double.pi) * 4) }
        let grid = HeightGrid(min: lo, max: hi, cellSizeM: 0.25) { p in 0.02 * p.x }
        let g = Green(name: "plane", stimpFt: 10, outline: outline, heights: grid, cups: [Vec2(2, 0)])
        let m = SlopeMap.make(green: g, ball: Vec2(-2, 0), cup: Vec2(2, 0), size: 48)
        let inside = m.percent.compactMap { $0 }
        XCTAssertGreaterThan(inside.count, 48 * 48 / 2)
        for v in inside { XCTAssertEqual(v, 2, accuracy: 0.05) }
        XCTAssertNil(m.percent[0], "corner is off the round green")
        let b = m.pixel(of: Vec2(-2, 0)), c = m.pixel(of: Vec2(2, 0))
        XCTAssertLessThan(c.y, b.y, "cup above the ball")
        XCTAssertEqual(c.x, b.x, accuracy: 1e-9)
        let back = m.greenPoint(x: c.x, y: c.y)
        XCTAssertEqual((back - Vec2(2, 0)).length, 0, accuracy: 1e-9)
        // Left of the putt (+y) is to the left in the picture.
        XCTAssertLessThan(m.pixel(of: Vec2(0, 2)).x, m.pixel(of: Vec2(0, -2)).x)
        let s = LieSlope(green: g, ball: Vec2(-2, 0), cup: Vec2(2, 0))
        XCTAssertEqual(s.upPercent, 2, accuracy: 0.05)
        XCTAssertEqual(s.leftHighPercent, 0, accuracy: 0.05)
    }
}
