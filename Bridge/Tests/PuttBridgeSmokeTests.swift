import PuttBridge
import XCTest

/// CI smoke test: OpenCV is linked and ArUco detection works through the bridge.
final class PuttBridgeSmokeTests: XCTestCase {
    func testVersion() {
        XCTAssertTrue(PIWOpenCV.opencvVersion.hasPrefix("4."), PIWOpenCV.opencvVersion)
    }

    func testDetectsGeneratedMarker() throws {
        let side = 120, canvasW = 400, canvasH = 300, ox = 150, oy = 90
        let marker = try XCTUnwrap(PIWOpenCV.markerImage(withID: 2, sidePx: side))
        XCTAssertEqual(marker.count, side * side)

        // White canvas with padded rows (bytesPerRow > width), marker pasted at (ox, oy).
        let bytesPerRow = canvasW + 16
        var canvas = [UInt8](repeating: 255, count: bytesPerRow * canvasH)
        marker.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            for y in 0..<side {
                for x in 0..<side {
                    canvas[(oy + y) * bytesPerRow + ox + x] = src[y * side + x]
                }
            }
        }

        let found = canvas.withUnsafeBufferPointer {
            PIWOpenCV.detectMarkers(inLuma: $0.baseAddress!, width: canvasW, height: canvasH, bytesPerRow: bytesPerRow)
        }
        XCTAssertEqual(found.count, 1)
        let m = try XCTUnwrap(found.first)
        XCTAssertEqual(m.markerID, 2)

        // Outer corners sit on pixel boundaries: TL at (ox - 0.5, oy - 0.5), etc.
        let s = Double(side), x0 = Double(ox) - 0.5, y0 = Double(oy) - 0.5
        let expected = [x0, y0, x0 + s, y0, x0 + s, y0 + s, x0, y0 + s]
        for (got, want) in zip(m.corners.map(\.doubleValue), expected) {
            XCTAssertEqual(got, want, accuracy: 0.5)
        }
    }

    func testRejectsBadInput() {
        XCTAssertNil(PIWOpenCV.markerImage(withID: 99, sidePx: 100))
        let empty = [UInt8](repeating: 255, count: 100 * 100)
        let found = empty.withUnsafeBufferPointer {
            PIWOpenCV.detectMarkers(inLuma: $0.baseAddress!, width: 100, height: 100, bytesPerRow: 100)
        }
        XCTAssertTrue(found.isEmpty)
    }

    /// Axis-aligned 9x6 board (10x7 squares of 30 px) on white, padded rows.
    func testFindsChessboard() throws {
        let sq = 30, w = 640, h = 480, ox = 170, oy = 135, bytesPerRow = w + 32
        var img = [UInt8](repeating: 255, count: bytesPerRow * h)
        for y in 0..<(7 * sq) {
            for x in 0..<(10 * sq) where (x / sq + y / sq) % 2 == 0 {
                img[(oy + y) * bytesPerRow + ox + x] = 0
            }
        }
        for quick in [false, true] {
            let xy = try XCTUnwrap(img.withUnsafeBufferPointer {
                PIWOpenCV.findChessboard(inLuma: $0.baseAddress!, width: w, height: h, bytesPerRow: bytesPerRow,
                                         cols: 9, rows: 6, quick: quick)
            }, "quick=\(quick)")
            XCTAssertEqual(xy.count, 9 * 6 * 2)
            // Inner corners sit on pixel boundaries: (ox + k*sq - 0.5, oy + j*sq - 0.5).
            let expected = (1...6).flatMap { j in (1...9).map { i in (Double(ox + i * sq) - 0.5, Double(oy + j * sq) - 0.5) } }
            let got = stride(from: 0, to: xy.count, by: 2).map { (xy[$0].doubleValue, xy[$0 + 1].doubleValue) }
            let fwd = zip(got, expected).map { hypot($0.0 - $1.0, $0.1 - $1.1) }.max()!
            let rev = zip(got, expected.reversed()).map { hypot($0.0 - $1.0, $0.1 - $1.1) }.max()!
            XCTAssertLessThan(min(fwd, rev), quick ? 1.5 : 0.3, "quick=\(quick)")
        }
    }

    /// Corner views projected through a known pinhole lens; calibration must recover it.
    func testCalibratesKnownLens() {
        let fx = 1000.0, cx = 960.0, cy = 540.0, sq = 0.025
        var views: [[NSNumber]] = []
        for k in 0..<12 {
            let ax = 0.3 * Double(k % 3 - 1), ay = 0.3 * Double((k / 3) % 3 - 1), dist = 0.6 + 0.05 * Double(k % 4)
            let shiftX = 0.08 * Double(k % 4) - 0.12, shiftY = 0.06 * Double((k / 4) % 3) - 0.06
            var xy: [NSNumber] = []
            for j in 0..<6 {
                for i in 0..<9 {
                    // Board point, centered, rotated about x then y, then pushed out to `dist`.
                    let bx = (Double(i) - 4) * sq, by = (Double(j) - 2.5) * sq
                    let y1 = by * cos(ax), z1 = by * sin(ax)
                    let x2 = bx * cos(ay) + z1 * sin(ay), z2 = -bx * sin(ay) + z1 * cos(ay)
                    let X = x2 + shiftX, Y = y1 + shiftY, Z = z2 + dist
                    xy.append(NSNumber(value: fx * X / Z + cx))
                    xy.append(NSNumber(value: fx * Y / Z + cy))
                }
            }
            views.append(xy)
        }
        let r = PIWOpenCV.calibrateLens(withViews: views, cols: 9, rows: 6, squareSizeM: sq, width: 1920, height: 1080, fisheye: false)
        XCTAssertTrue(r.ok, r.error)
        XCTAssertLessThan(r.rmsPx, 0.01)
        XCTAssertEqual(r.cameraMatrix[0].doubleValue, fx, accuracy: 1.0)
        XCTAssertEqual(r.cameraMatrix[2].doubleValue, cx, accuracy: 1.0)
        XCTAssertEqual(r.cameraMatrix[5].doubleValue, cy, accuracy: 1.0)
        XCTAssertEqual(r.distortion.count, 5)
        XCTAssertEqual(r.perViewRmsPx.count, views.count)

        let tooFew = PIWOpenCV.calibrateLens(withViews: Array(views.prefix(2)), cols: 9, rows: 6, squareSizeM: sq,
                                             width: 1920, height: 1080, fisheye: false)
        XCTAssertFalse(tooFew.ok)
        XCTAssertFalse(tooFew.error.isEmpty)
    }
}
