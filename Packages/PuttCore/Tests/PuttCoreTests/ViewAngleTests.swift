import Foundation
import XCTest
@testable import PuttCore
import PuttFixtures

/// How the camera's angle affects accuracy. Overhead vs. a side view from across the line.
/// Everything a real setup adds is simulated: rendered tape crosses found by the finder, tape
/// readings rounded to 1/16 in plus ±1/32 in of slop, and 0.2 px of noise on every ball center.
/// Camera looking down at `elevationDeg` below horizontal from across the line (y > 0 side).
func viewCamera(elevationDeg: Double, heightM: Double) -> DownCamera {
    var c = DownCamera()
    let tilt = (90 - elevationDeg) * .pi / 180
    c.tiltX = tilt
    c.tiltY = 0.01
    c.yaw = 0.02
    // Aim the optical axis at the ball line (y = 0), x = 0.5 m.
    c.center = (x: 0.5, y: heightM * tan(tilt), z: heightM)
    return c
}

final class ViewAngleTests: XCTestCase {
    struct Report {
        var crossErrorPx: Double
        var dirSigmaDeg: Double
        var dirBiasDeg: Double
        var speedSigmaPct: Double
        var speedBiasPct: Double
        var heightM: Double
        var tiltDeg: Double
    }

    func run(_ cam: DownCamera, label: String, armM: Double = 0.038, exactCrosses: Bool = false) throws -> Report {
        // Crosses where the app's yellow boxes are, wherever they land on the floor.
        // A row too far away (or past the horizon) moves toward the middle of the picture until it
        // lands on the floor within 1.6 m of the camera.
        func onFloor(_ row: Double) -> Bool {
            [0.09, 0.5, 0.91].allSatisfy { x in
                guard let p = cam.toPlane(x * 1920, row * 1080) else { return false }
                return hypot(p.0 - cam.center.x, p.1 - cam.center.y) < 1.6
            }
        }
        var top = 0.15, bottom = 0.85
        while !onFloor(top) && top < 0.45 { top += 0.01 }
        while !onFloor(bottom) && bottom > 0.55 { bottom -= 0.01 }
        let zones = [(0.09, top), (0.91, top), (0.91, bottom), (0.09, bottom), (0.50, top)]
        let truth = zones.map { z -> Vec2 in
            let p = cam.toPlane(z.0 * 1920, z.1 * 1080)!
            return Vec2(p.0, p.1)
        }
        var found: [Vec2] = []
        var worstCross = 0.0
        if exactCrosses {
            // Perfect cross centers plus 0.15 px of noise: isolates what the angle does to the ball.
            var g = FixtureRNG(seed: 5)
            found = truth.map { cam.project($0.x, $0.y) + Vec2(g.gaussian() * 0.15, g.gaussian() * 0.15) }
        }
        let img = exactCrosses ? nil : renderMat(cam, crosses: truth, armM: armM)
        for c in truth where !exactCrosses {
            guard let img else { break }
            let p = cam.project(c.x, c.y)
            let f = try TapeCrossFinder.find(in: img, near: p + Vec2(9, -7), lens: cam.lens).get()
            found.append(f.centerPx)
            worstCross = max(worstCross, (f.centerPx - p).length)
        }

        var rng = FixtureRNG(seed: 11)
        var dirErr: [Double] = [], spdErr: [Double] = []
        var height = 0.0, tilt = 0.0
        let ab = truth[1] - truth[0]
        let lineAngle = atan2(ab.y, ab.x)
        let r = Ball.radiusM
        for _ in 0..<20 {
            // A fresh set of tape readings each time.
            let d = measuredDistances(truth).map {
                MeasuredDistance(a: $0.a, b: $0.b, meters: $0.meters + (rng.uniform() * 2 - 1) * 0.0254 / 32)
            }
            let layout = try MarkerLayoutSolver.solve(markerCount: 5, distances: d).get()
            let mat = try MatCalibration.solve(layout: layout, crossesPx: found, lens: cam.lens, lensCreatedAt: Date(),
                                               cameraID: "t", cameraName: "t", createdAt: Date()).get()
            height = mat.cameraHeightM
            tilt = Units.degrees(fromRadians: mat.tiltRad)
            for _ in 0..<25 {
                // A putt along the A→B line through the middle of the view, 1.5 m/s, 0.5° right of the line.
                let startDir = lineAngle - 0.5 * .pi / 180
                let mid = (truth[0] + truth[1] + truth[2] + truth[3]) / 4
                let speed = 1.5, fps = 60.0
                var ts: [Double] = [], xs: [Double] = [], ys: [Double] = []
                for k in 0..<12 {
                    let t = Double(k) / fps
                    let along = -0.15 + speed * t
                    let w = mid + Vec2(cos(startDir), sin(startDir)) * along
                    let px = cam.project(w.x, w.y, r) + Vec2(rng.gaussian() * 0.2, rng.gaussian() * 0.2)
                    guard let m = mat.matPoint(fromPixel: px, lens: cam.lens, heightM: r) else { continue }
                    ts.append(t); xs.append(m.x); ys.append(m.y)
                }
                func slope(_ a: [Double], _ b: [Double]) -> Double {
                    let ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
                    var num = 0.0, den = 0.0
                    for (x, y) in zip(a, b) { num += (x - ma) * (y - mb); den += (x - ma) * (x - ma) }
                    return num / den
                }
                let vx = slope(ts, xs), vy = slope(ts, ys)
                // Mat frame: x along A→B. Truth: 0.5° right of that.
                dirErr.append(Units.degrees(fromRadians: atan2(vy, vx)) - (-0.5))
                spdErr.append(((vx * vx + vy * vy).squareRoot() - speed) / speed * 100)
            }
        }
        func stats(_ v: [Double]) -> (Double, Double) {
            let m = v.reduce(0, +) / Double(v.count)
            return (m, (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot())
        }
        let (db, ds) = stats(dirErr), (sb, ss) = stats(spdErr)
        let rep = Report(crossErrorPx: worstCross, dirSigmaDeg: ds, dirBiasDeg: db, speedSigmaPct: ss, speedBiasPct: sb,
                         heightM: height, tiltDeg: tilt)
        print(String(format: "%@: crosses within %.2f px · start direction %.3f° ± %.3f° · speed %.2f%% ± %.2f%% · solved height %.2f m, tilt %.1f°",
                     label, rep.crossErrorPx, rep.dirBiasDeg, rep.dirSigmaDeg, rep.speedBiasPct, rep.speedSigmaPct, rep.heightM, rep.tiltDeg))
        return rep
    }

    func testOverheadVsSideViews() throws {
        let overhead = try run(viewCamera(elevationDeg: 90, heightM: 1.52), label: "overhead 5 ft      ")
        let side45 = try run(viewCamera(elevationDeg: 45, heightM: 0.91), label: "side 45°, 3 ft up  ")
        // Lower views: crosses taken as found to 0.15 px (the real finder still needs work there).
        let side25 = try run(viewCamera(elevationDeg: 25, heightM: 0.46), label: "side 25°, 1.5 ft up, 6 in crosses", armM: 0.076)
        _ = try run(viewCamera(elevationDeg: 15, heightM: 0.30), label: "side 15°, 1 ft up*   ", exactCrosses: true)
        _ = try run(viewCamera(elevationDeg: 8, heightM: 0.15), label: "side 8°, 6 in up*    ", exactCrosses: true)
        // SPEC targets: start direction ±0.5°, speed ±3%. Hold them at two standard deviations.
        for (name, r) in [("overhead", overhead), ("side 45", side45), ("side 25", side25)] {
            XCTAssertLessThan(abs(r.dirBiasDeg) + 2 * r.dirSigmaDeg, 0.5, name)
            XCTAssertLessThan(abs(r.speedBiasPct) + 2 * r.speedSigmaPct, 3, name)
        }
    }
}
