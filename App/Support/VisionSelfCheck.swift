import PuttBridge

/// Runs once at launch: renders an ArUco marker, detects it, and checks the corners.
/// Proves the native OpenCV code works on this Mac.
enum VisionSelfCheck {
    struct Result {
        let passed: Bool
        let summary: String
    }

    static func run() -> Result {
        let version = PIWOpenCV.opencvVersion
        let side = 120, w = 400, h = 300, ox = 150, oy = 90
        guard let marker = PIWOpenCV.markerImage(withID: 2, sidePx: side) else {
            return Result(passed: false, summary: "OpenCV \(version): couldn't render a test marker")
        }
        var canvas = [UInt8](repeating: 255, count: w * h)
        marker.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            for y in 0..<side {
                for x in 0..<side { canvas[(oy + y) * w + ox + x] = src[y * side + x] }
            }
        }
        let found = canvas.withUnsafeBufferPointer {
            PIWOpenCV.detectMarkers(inLuma: $0.baseAddress!, width: w, height: h, bytesPerRow: w)
        }
        guard found.count == 1, let m = found.first, m.markerID == 2 else {
            return Result(passed: false, summary: "OpenCV \(version): marker self-check FAILED (found \(found.count))")
        }
        let s = Double(side), x0 = Double(ox) - 0.5, y0 = Double(oy) - 0.5
        let expected = [x0, y0, x0 + s, y0, x0 + s, y0 + s, x0, y0 + s]
        let worst = zip(m.corners.map(\.doubleValue), expected).map { abs($0 - $1) }.max() ?? .infinity
        let passed = worst < 0.5
        return Result(passed: passed,
                      summary: "OpenCV \(version): marker self-check \(passed ? "passed" : "FAILED"), corner error \(String(format: "%.2f", worst)) px")
    }
}
