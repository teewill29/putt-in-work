import XCTest
@testable import PuttCore

final class HomographyTests: XCTestCase {
    let truth = Homography([1.8, 0.12, 410, -0.07, 1.75, 220, 0.00021, -0.00013, 1])!

    func grid() -> [Vec2] {
        (0..<5).flatMap { j in (0..<7).map { i in Vec2(Double(i) * 0.1, Double(j) * 0.08) } }.map { $0 * 1000 }
    }

    func testRecoversExactHomography() throws {
        let src = grid(), dst = src.compactMap(truth.apply)
        let h = try XCTUnwrap(Homography.fit(from: src, to: dst))
        for (a, b) in zip(h.m, truth.m) { XCTAssertEqual(a, b, accuracy: 1e-9 * max(1, abs(b))) }
        XCTAssertLessThan(h.residuals(from: src, to: dst).worst, 1e-6)
    }

    func testFourPointsSuffice() throws {
        let src = [Vec2(0, 0), Vec2(600, 0), Vec2(600, 400), Vec2(0, 400)], dst = src.compactMap(truth.apply)
        let h = try XCTUnwrap(Homography.fit(from: src, to: dst))
        XCTAssertLessThan(h.residuals(from: src, to: dst).worst, 1e-6)
        let mid = try XCTUnwrap(h.apply(Vec2(300, 200))), want = try XCTUnwrap(truth.apply(Vec2(300, 200)))
        XCTAssertLessThan((mid - want).length, 1e-6)
    }

    func testNoiseAveragesOut() throws {
        // Deterministic ±0.3 px pseudo-noise.
        let src = grid()
        let dst = src.compactMap(truth.apply).enumerated().map { i, p in
            p + Vec2(0.3 * sin(Double(i) * 12.9898), 0.3 * cos(Double(i) * 78.233))
        }
        let h = try XCTUnwrap(Homography.fit(from: src, to: dst))
        // Map error at the center of the grid well under the per-point noise.
        let c = Vec2(300, 160)
        XCTAssertLessThan((h.apply(c)! - truth.apply(c)!).length, 0.2)
    }

    func testInverse() throws {
        let inv = try XCTUnwrap(truth.inverse)
        for p in grid() {
            let back = try XCTUnwrap(inv.apply(try XCTUnwrap(truth.apply(p))))
            XCTAssertLessThan((back - p).length, 1e-8)
        }
    }

    func testDegenerateInputs() {
        let line = (0..<6).map { Vec2(Double($0), 2 * Double($0)) }
        XCTAssertNil(Homography.fit(from: line, to: line))
        XCTAssertNil(Homography.fit(from: [Vec2(0, 0), Vec2(1, 0), Vec2(0, 1)], to: [Vec2(0, 0), Vec2(1, 0), Vec2(0, 1)]))
        XCTAssertNil(Homography.fit(from: Array(repeating: Vec2(1, 1), count: 5), to: Array(repeating: Vec2(1, 1), count: 5)))
        XCTAssertNil(Homography([1, 0, 0, 0, 1, 0, 0, 0, 0]))
    }
}
