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

    func testMarkerStyleIsSavedAndKept() throws {
        let cam = PrintedMarkFinderTests.overhead(heightIn: 57, centerFt: 2.5, spacingM: 0.056)
        let truth = PrintedMarkFinderTests.crossings(spacingM: 0.056, ticksFt: [2, 3])
        let px = truth.map { cam.project($0.x, $0.y) }
        let layout = try MarkerLayout.printedMat(lineSpacingM: 0.056, tickPositionsM: [0, 0.3048]).get()
        var mat = try MatCalibration.solve(layout: layout, crossesPx: px, lens: cam.lens, lensCreatedAt: Date(timeIntervalSince1970: 0),
                                           cameraID: "c", cameraName: "c", createdAt: Date(timeIntervalSince1970: 0)).get()
        XCTAssertEqual(mat.style, .tapeCrosses)
        mat.markerStyle = .printedMat
        XCTAssertEqual(mat.markerLabels, ["top line, mark 1", "top line, mark 2", "bottom line, mark 1", "bottom line, mark 2"])
        let back = try MatCalibration.decode(mat.jsonData())
        XCTAssertEqual(back.style, .printedMat)
        let moved = try mat.refitted(crossesPx: px.map { $0 + Vec2(3, 1) }, lens: cam.lens, at: Date()).get()
        XCTAssertEqual(moved.style, .printedMat)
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

/// The finder on a rendered putting mat: two thin printed lines, short tick marks at each foot,
/// a printed number between the lines, seen from overhead through a distorting lens.
final class PrintedMarkFinderTests: XCTestCase {
    static let inch = 0.0254

    /// Crossings in mat coordinates: line 1 (y = 0) at each foot mark, then line 2 (y = spacing).
    static func crossings(spacingM: Double, ticksFt: [Double]) -> [Vec2] {
        ticksFt.map { Vec2($0 * 12 * inch, 0) } + ticksFt.map { Vec2($0 * 12 * inch, spacingM) }
    }

    static func render(_ cam: DownCamera, spacingM: Double, ticksFt: [Double], lineWidthM: Double,
                       tickHalfM: Double, noise: Double = 2.5) -> GrayImage {
        var specs: [TapeCrossSpec] = []
        for c in crossings(spacingM: spacingM, ticksFt: ticksFt) {
            var s = TapeCrossSpec(centerX: c.x, centerY: c.y, angleRad: 0, stripWidth: lineWidthM, armLength: 6 * inch)
            s.secondArmLength = tickHalfM
            specs.append(s)
        }
        // The printed foot number between the lines, a little past each mark.
        for f in ticksFt {
            var n = TapeCrossSpec(centerX: f * 12 * inch + 0.3 * inch, centerY: spacingM / 2, angleRad: 0,
                                  stripWidth: 0.25 * inch, armLength: 0.12 * inch)
            n.secondArmLength = 0.12 * inch
            specs.append(n)
        }
        let regions = crossings(spacingM: spacingM, ticksFt: ticksFt).map { c -> (Int, Int, Int, Int) in
            let p = cam.project(c.x, c.y)
            return (Int(p.x) - 175, Int(p.y) - 175, Int(p.x) + 175, Int(p.y) + 175)
        }
        let px = TapeCrossRenderer.render(width: cam.width, height: cam.height, crosses: specs, regions: regions,
                                          pixelToPlane: { cam.toPlane($0, $1) }, matLuma: 20, tapeLuma: 200,
                                          noiseSigma: noise, supersample: 3)
        return GrayImage(width: cam.width, height: cam.height, bytesPerRow: cam.width, pixels: px)!
    }

    static func overhead(heightIn: Double, centerFt: Double, spacingM: Double) -> DownCamera {
        var cam = DownCamera()
        cam.center = (x: centerFt * 12 * inch, y: spacingM / 2 + 0.01, z: heightIn * inch)
        cam.tiltX = 0.02
        cam.tiltY = -0.015
        cam.yaw = 0.03
        return cam
    }

    func testFindsPrintedCrossingsToSubPixel() throws {
        let inch = Self.inch
        for (lineW, label) in [(3.0, "3 mm lines"), (2.0, "2 mm lines")] {
            let spacing = 2.2 * inch, ticks = [2.0, 3, 4]
            let cam = Self.overhead(heightIn: 57, centerFt: 2.5, spacingM: spacing)
            let img = Self.render(cam, spacingM: spacing, ticksFt: ticks, lineWidthM: lineW / 1000, tickHalfM: 0.5 * inch)
            var worst = 0.0
            var found: [Vec2] = []
            for (i, c) in Self.crossings(spacingM: spacing, ticksFt: ticks).enumerated() {
                let truth = cam.project(c.x, c.y)
                // A click a few pixels off.
                let click = truth + Vec2(Double(i % 3) * 4 - 4, Double(i % 2) * 6 - 3)
                let r = TapeCrossFinder.find(in: img, near: click, lens: cam.lens, config: .printedMat)
                guard case .success(let x) = r else { return XCTFail("\(label) crossing \(i): \(r)") }
                worst = max(worst, (x.centerPx - truth).length)
                found.append(x.centerPx)
            }
            print(String(format: "printed crossings, %@: worst %.3f px", label, worst))
            XCTAssertLessThan(worst, 0.3, label)

            // End to end: the mat from the found crossings and the tape readings.
            let layout = try MarkerLayout.printedMat(lineSpacingM: spacing, tickPositionsM: [0, 12 * inch, 24 * inch]).get()
            let mat = try MatCalibration.solve(layout: layout, crossesPx: found, lens: cam.lens, lensCreatedAt: Date(),
                                               cameraID: "t", cameraName: "t", createdAt: Date()).get()
            XCTAssertEqual(mat.quality, .good, label)
            XCTAssertEqual(mat.cameraHeightM, 57 * inch, accuracy: 0.01, label)
        }
    }

    func testRejectsAPlainLine() {
        let inch = Self.inch
        let spacing = 2.2 * inch
        let cam = Self.overhead(heightIn: 57, centerFt: 2.5, spacingM: spacing)
        let img = Self.render(cam, spacingM: spacing, ticksFt: [2, 3, 4], lineWidthM: 0.003, tickHalfM: 0.5 * inch)
        // Halfway between two marks there's only the line.
        let p = cam.project(2.5 * 12 * inch, 0)
        if case .success = TapeCrossFinder.find(in: img, near: p, lens: cam.lens, config: .printedMat) {
            XCTFail("found a crossing on a plain line")
        }
    }
}
