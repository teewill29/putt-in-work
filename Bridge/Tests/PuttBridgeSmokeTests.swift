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
}
