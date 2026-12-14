import Foundation
import XCTest
@testable import PuttCore
import PuttFixtures

/// Overhead camera over a putting mat, calibrated from the crossings of its two printed lines
/// with the printed foot marks instead of tape crosses. The crossings are 2–3 in apart across
/// the line, so the grid is long and thin; this checks that is still enough.
final class PrintedMatTests: XCTestCase {
    struct Result { var dirBiasDeg, dirSigmaDeg, speedBiasPct, speedSigmaPct: Double }

    /// `ticksFt`: the foot marks in view. Camera centered over `centerFt` along the mat.
    func simulate(heightIn: Double, centerFt: Double, lineSpacingIn: Double, ticksFt: [Double],
                  pointNoisePx: Double, tiltDeg: Double = 3) throws -> Result {
        let inch = 0.0254
        var cam = viewCamera(elevationDeg: 90 - tiltDeg, heightM: heightIn * inch)
        cam.center.x = centerFt * 12 * inch
        let s = lineSpacingIn * inch
        let truth = ticksFt.map { Vec2($0 * 12 * inch, 0) } + ticksFt.map { Vec2($0 * 12 * inch, s) }
        for p in truth {
            let px = cam.project(p.x, p.y)
            XCTAssert(px.x > 40 && px.x < 1880 && px.y > 40 && px.y < 1040, "crossing out of view at \(p)")
        }
        var rng = FixtureRNG(seed: 3)
        var dirErr: [Double] = [], spdErr: [Double] = []
        for _ in 0..<40 {
            // Tape readings: the line spacing and each tick from the first, ±1/32 in each.
            let slop = { (rng.uniform() * 2 - 1) * inch / 32 }
            let ticks = ticksFt.enumerated().map { $0.offset == 0 ? 0 : ($0.element - ticksFt[0]) * 12 * inch + slop() }
            let layout = try MarkerLayout.printedMat(lineSpacingM: s + slop(), tickPositionsM: ticks).get()
            let found = truth.map { cam.project($0.x, $0.y) + Vec2(rng.gaussian(), rng.gaussian()) * pointNoisePx }
            let mat = try MatCalibration.solve(layout: layout, crossesPx: found, lens: cam.lens, lensCreatedAt: Date(),
                                               cameraID: "t", cameraName: "t", createdAt: Date()).get()
            let r = Ball.radiusM
            for _ in 0..<25 {
                // Ball from the 1 ft mark, midway between the lines, 1.5 m/s, 0.5° right, 30 fps.
                let startDir = -0.5 * .pi / 180, speed = 1.5, fps = 30.0
                var ts: [Double] = [], xs: [Double] = [], ys: [Double] = []
                for k in 0..<12 {
                    let t = Double(k) / fps
                    let w = Vec2(12 * inch, s / 2) + Vec2(cos(startDir), sin(startDir)) * (speed * t)
                    let px = cam.project(w.x, w.y, r) + Vec2(rng.gaussian(), rng.gaussian()) * 0.2
                    guard let m = mat.matPoint(fromPixel: px, lens: cam.lens, heightM: r) else { continue }
                    ts.append(t); xs.append(m.x); ys.append(m.y)
                }
                func slope(_ a: [Double], _ b: [Double]) -> Double {
                    let ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
                    var n = 0.0, d = 0.0
                    for (x, y) in zip(a, b) { n += (x - ma) * (y - mb); d += (x - ma) * (x - ma) }
                    return n / d
                }
                let vx = slope(ts, xs), vy = slope(ts, ys)
                // The mat frame's y may point either way across the lines; compare magnitudes of the turn.
                dirErr.append(abs(Units.degrees(fromRadians: atan2(vy, vx))) - 0.5)
                spdErr.append(((vx * vx + vy * vy).squareRoot() - speed) / speed * 100)
            }
        }
        func stats(_ v: [Double]) -> (Double, Double) {
            let m = v.reduce(0, +) / Double(v.count)
            return (m, (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot())
        }
        let (db, ds) = stats(dirErr), (sb, ss) = stats(spdErr)
        return Result(dirBiasDeg: db, dirSigmaDeg: ds, speedBiasPct: sb, speedSigmaPct: ss)
    }

    func testPrintedMatMeetsTargets() throws {
        let cases: [(String, Double, Double, [Double])] = [
            ("57 in up over 2.5 ft, marks 2–4 ft", 57, 2.5, [2, 3, 4]),
            ("48 in up over 2 ft, marks 2–3 ft", 48, 2.0, [2, 3]),
        ]
        for (label, h, c, ticks) in cases {
            for spacing in [2.2, 3.0] {
                let r = try simulate(heightIn: h, centerFt: c, lineSpacingIn: spacing, ticksFt: ticks, pointNoisePx: 0.3)
                print(String(format: "printed mat, %@, lines %.1f in apart: start direction %.3f° ± %.3f° · speed %.2f%% ± %.2f%%",
                             label, spacing, r.dirBiasDeg, r.dirSigmaDeg, r.speedBiasPct, r.speedSigmaPct))
                // SPEC targets at two standard deviations: start direction ±0.5°, speed ±3%.
                XCTAssertLessThan(abs(r.dirBiasDeg) + 2 * r.dirSigmaDeg, 0.5, label)
                XCTAssertLessThan(abs(r.speedBiasPct) + 2 * r.speedSigmaPct, 3, label)
            }
        }
    }

    func testPrintedMatLayout() throws {
        let l = try MarkerLayout.printedMat(lineSpacingM: 0.06, tickPositionsM: [0.6, 0.9, 1.2]).get()
        XCTAssertEqual(l.positions.count, 6)
        XCTAssertEqual(l.positions[1].x, 0.3, accuracy: 1e-12)
        XCTAssertEqual(l.positions[1].y, 0)
        XCTAssertEqual(l.positions[5].x, 0.6, accuracy: 1e-12)
        XCTAssertEqual(l.positions[5].y, 0.06)
        XCTAssertThrowsError(try MarkerLayout.printedMat(lineSpacingM: 0.06, tickPositionsM: [0.6]).get())
        XCTAssertThrowsError(try MarkerLayout.printedMat(lineSpacingM: 0.06, tickPositionsM: [0.9, 0.6]).get())
    }
}
