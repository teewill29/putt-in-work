import XCTest
@testable import PuttCore

/// A green that is one uniform plane, as big as needed.
private func planeGreen(slope: Vec2, stimp: Double = 10) -> Green {
    let grid = HeightGrid(min: Vec2(-30, -30), max: Vec2(30, 30), cellSizeM: 0.5) { slope.dot($0) }
    let outline = [Vec2(-29, -29), Vec2(29, -29), Vec2(29, 29), Vec2(-29, 29)]
    return Green(name: "plane", stimpFt: stimp, outline: outline, heights: grid, cups: [])
}

final class HeightGridTests: XCTestCase {
    func testPlaneIsExactEverywhereIncludingEdges() {
        let g = HeightGrid(min: Vec2(0, 0), max: Vec2(5, 4), cellSizeM: 0.25) { 0.02 * $0.x - 0.013 * $0.y + 0.1 }
        for p in [Vec2(0.1, 0.1), Vec2(2.37, 1.91), Vec2(4.99, 3.99), Vec2(-0.5, 2), Vec2(5.6, 4.4)] {
            let s = g.sample(p)
            XCTAssertEqual(s.height, 0.02 * p.x - 0.013 * p.y + 0.1, accuracy: 1e-6)
            XCTAssertEqual(s.gradient.x, 0.02, accuracy: 2e-5)  // Float32 heights
            XCTAssertEqual(s.gradient.y, -0.013, accuracy: 2e-5)
        }
    }

    func testSmoothSurfaceAndGradient() {
        func f(_ p: Vec2) -> Double { 0.2 * exp(-((p.x - 2) * (p.x - 2) + (p.y - 1.5) * (p.y - 1.5)) / (2 * 1.5 * 1.5)) }
        let g = HeightGrid(min: Vec2(-3, -3), max: Vec2(7, 6), cellSizeM: 0.25, height: f)
        var worstH = 0.0, worstG = 0.0
        var y = -1.0
        while y < 4 {
            var x = 0.0
            while x < 4 {
                let p = Vec2(x, y), h = 1e-5
                let gx = (f(p + Vec2(h, 0)) - f(p - Vec2(h, 0))) / (2 * h)
                let gy = (f(p + Vec2(0, h)) - f(p - Vec2(0, h))) / (2 * h)
                let s = g.sample(p)
                worstH = max(worstH, abs(s.height - f(p)))
                worstG = max(worstG, (s.gradient - Vec2(gx, gy)).length)
                x += 0.13
            }
            y += 0.11
        }
        XCTAssertLessThan(worstH, 0.0005)   // half a millimeter
        XCTAssertLessThan(worstG, 0.002)    // 0.2 % slope
    }

    func testGradientIsContinuousAcrossCells() {
        let g = HeightGrid(min: Vec2(0, 0), max: Vec2(4, 4), cellSizeM: 0.5) { sin($0.x) * 0.1 + cos($0.y * 1.3) * 0.05 }
        for x in [1.0, 1.5, 2.0] {
            let a = g.gradient(at: Vec2(x - 1e-7, 1.7)), b = g.gradient(at: Vec2(x + 1e-7, 1.7))
            XCTAssertEqual((a - b).length, 0, accuracy: 1e-5)
        }
    }
}

final class SlopeRollTests: XCTestCase {
    private let sim = RollSimulator()

    func testStraightUphillAndDownhill() {
        let aR = GreenSpeed.rollingResistanceMps2(stimpFt: 10)
        let k = Physics.rollingSlopeFactor * Physics.gravityMps2
        for slope in [0.01, 0.02, 0.03] {
            let g = planeGreen(slope: Vec2(slope, 0))
            for v0 in [1.0, 2.0, 3.0] {
                let up = sim.simulate(on: g, from: .zero, launchSpeedMps: v0, directionRad: 0)
                let wantUp = v0 * v0 / (2 * (aR + k * slope))
                XCTAssertEqual(up.finalPosition.x, wantUp, accuracy: wantUp * 0.005, "uphill \(slope) at \(v0)")
                let down = sim.simulate(on: g, from: .zero, launchSpeedMps: v0, directionRad: .pi)
                let wantDown = v0 * v0 / (2 * (aR - k * slope))
                XCTAssertEqual(-down.finalPosition.x, wantDown, accuracy: wantDown * 0.005, "downhill \(slope) at \(v0)")
            }
        }
    }

    func testSideSlopeBreaksDownhillMoreAsItSlows() {
        // Ground rises to the left (+y): the ball breaks right (−y).
        let g = planeGreen(slope: Vec2(0, 0.02))
        let r = sim.simulate(on: g, from: .zero, launchSpeedMps: 2.5, directionRad: 0)
        XCTAssertLessThan(r.finalPosition.y, -0.1)
        // Break per meter grows along the path.
        let pts = r.samples.map(\.position)
        func headingAt(_ i: Int) -> Double { let d = pts[i + 1] - pts[i]; return atan2(d.y, d.x) }
        let early = headingAt(pts.count / 5), late = headingAt(pts.count * 4 / 5)
        XCTAssertLessThan(late, early)
    }

    func testStopRule() {
        let stays = planeGreen(slope: Vec2(0.02, 0))
        XCTAssertEqual(sim.simulate(on: stays, from: .zero, initialVelocity: .zero).finalPosition.length, 0, accuracy: 1e-9)
        let rolls = planeGreen(slope: Vec2(0.09, 0))
        let r = RollSimulator(maxDurationSec: 3).simulate(on: rolls, from: .zero, initialVelocity: .zero)
        XCTAssertLessThan(r.finalPosition.x, -0.1)
    }

    func testFringeIsSlower() {
        var g = planeGreen(slope: .zero)
        g.outline = [Vec2(-1, -5), Vec2(1, -5), Vec2(1, 5), Vec2(-1, 5)]
        let r = sim.simulate(on: g, from: .zero, launchSpeedMps: 2, directionRad: 0)
        let aR = g.rollingResistanceOnGreenMps2
        // 1 m on the green, the rest on fringe at 3×.
        let vEdge2 = 4 - 2 * aR * 1
        XCTAssertEqual(r.finalPosition.x, 1 + vEdge2 / (2 * 3 * aR), accuracy: 0.01)
    }
}

final class GreenFileTests: XCTestCase {
    func testRoundTripThroughJSON() throws {
        let g = GreenGenerator.make(seed: 42)
        let data = try JSONEncoder().encode(g)
        let back = try JSONDecoder().decode(Green.self, from: data)
        XCTAssertEqual(back, g)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["version"] as? Int, 1)
        XCTAssertNotNil((obj["grid"] as? [String: Any])?["heightsM"] as? String)
    }

    func testReadsTheSpecExampleShape() throws {
        let hs = [Float](repeating: 0.25, count: 6)
        var d = Data()
        for h in hs { var le = h.bitPattern.littleEndian; withUnsafeBytes(of: &le) { d.append(contentsOf: $0) } }
        let json = """
        {"version":1,"name":"Hole 7","stimp":10.5,"outline":[[0,0],[4,0],[4,3],[0,3]],
         "grid":{"originM":[-1,-1],"cellSizeM":2,"cols":3,"rows":2,"heightsM":"\(d.base64EncodedString())"},
         "cups":[[2,1.5]],"fringeMultiplier":2.5}
        """
        let g = try JSONDecoder().decode(Green.self, from: Data(json.utf8))
        XCTAssertEqual(g.stimpFt, 10.5)
        XCTAssertEqual(g.cups, [Vec2(2, 1.5)])
        XCTAssertEqual(g.height(at: Vec2(1, 1)), 0.25, accuracy: 1e-6)
        XCTAssertEqual(g.rollingResistanceMps2(at: Vec2(9, 9)), 2.5 * g.rollingResistanceOnGreenMps2, accuracy: 1e-12)
    }
}

final class GreenGeneratorTests: XCTestCase {
    func testSameSeedSameGreen() {
        XCTAssertEqual(GreenGenerator.make(seed: 7), GreenGenerator.make(seed: 7))
        XCTAssertNotEqual(GreenGenerator.make(seed: 7).outline, GreenGenerator.make(seed: 8).outline)
    }

    func testGreensMeetTheLimits() {
        for seed in UInt64(1)...12 {
            let g = GreenGenerator.make(seed: seed)
            XCTAssertTrue((450...650).contains(g.areaM2), "area \(g.areaM2)")
            XCTAssertGreaterThanOrEqual(g.cups.count, 4)
            for c in g.cups {
                XCTAssertTrue(g.contains(c))
                XCTAssertLessThan(GreenGenerator.maxSlope(g, around: c, radius: 1), 0.03)
            }
            // Slope under 5 % on the green (spot check on a fine lattice).
            var worst = 0.0
            for p in g.outline.indices.map({ g.outline[$0] * 0.95 }) { worst = max(worst, g.gradient(at: p).length) }
            XCTAssertLessThan(worst, 0.05)
            // Something to read: not all flat.
            XCTAssertGreaterThan(g.cups.map { g.gradient(at: $0).length }.max()!, 0.003)
        }
    }

    func testStartSpotsRespectBandAndEdge() {
        let g = GreenGenerator.make(seed: 3)
        var rng = SplitMix64(seed: 99)
        let band = Units.meters(fromFeet: 8)...Units.meters(fromFeet: 45)
        for c in g.cups {
            for _ in 0..<20 {
                guard let s = GreenGenerator.startSpot(on: g, cup: c, bandM: band, rng: &rng) else { continue }
                XCTAssertTrue(band.contains((s - c).length))
                XCTAssertGreaterThanOrEqual(g.insetDistance(s), 0.5)
            }
        }
    }
}
