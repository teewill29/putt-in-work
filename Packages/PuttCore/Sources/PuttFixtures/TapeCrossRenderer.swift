import Foundation

/// Renders crosses of light tape on a dark mat, for testing the cross finder. Independent of
/// PuttCore: the caller supplies the image → mat-plane map (lens, pose) as a closure.
public struct TapeCrossSpec: Sendable {
    /// Center on the mat plane (any units, same as width and arm).
    public var centerX: Double
    public var centerY: Double
    /// Direction of the first strip on the plane; the second is `crossAngleRad` from it.
    public var angleRad: Double
    public var crossAngleRad: Double = .pi / 2
    public var stripWidth: Double
    /// Half-length of each strip.
    public var armLength: Double
    /// Which arms exist: strip 0 −/+, strip 1 −/+ (for testing L- and T-shapes).
    public var arms: [Bool] = [true, true, true, true]
    /// Half-length of the second strip, if different (a printed line crossed by a short tick).
    public var secondArmLength: Double?

    public init(centerX: Double, centerY: Double, angleRad: Double, stripWidth: Double, armLength: Double) {
        self.centerX = centerX
        self.centerY = centerY
        self.angleRad = angleRad
        self.stripWidth = stripWidth
        self.armLength = armLength
    }

    func contains(_ x: Double, _ y: Double) -> Bool {
        let dx = x - centerX, dy = y - centerY
        for k in 0..<2 {
            let a = angleRad + (k == 0 ? 0 : crossAngleRad)
            let ux = cos(a), uy = sin(a)
            let t = dx * ux + dy * uy, s = -dx * uy + dy * ux
            guard abs(s) <= stripWidth / 2 else { continue }
            // The overlap square always exists; arms extend from it.
            if abs(t) <= stripWidth / 2 { return true }
            let len = k == 1 ? (secondArmLength ?? armLength) : armLength
            if t < 0 && arms[2 * k] && t >= -len { return true }
            if t > 0 && arms[2 * k + 1] && t <= len { return true }
        }
        return false
    }
}

public enum TapeCrossRenderer {
    /// Pixel (i, j) is centered at (i, j). `regions` limits supersampling to boxes around the
    /// crosses (x0, y0, x1, y1 in pixels); everything else is plain mat.
    public static func render(width: Int, height: Int, crosses: [TapeCrossSpec],
                              regions: [(Int, Int, Int, Int)],
                              pixelToPlane: (Double, Double) -> (Double, Double)?,
                              matLuma: Double = 22, tapeLuma: Double = 175, noiseSigma: Double = 2.5,
                              supersample: Int = 4, blurRadius: Int = 1, seed: UInt64 = 7) -> [UInt8] {
        var img = [Double](repeating: matLuma, count: width * height)
        let ss = supersample
        for (rx0, ry0, rx1, ry1) in regions {
            for j in max(0, ry0)...min(height - 1, ry1) {
                for i in max(0, rx0)...min(width - 1, rx1) {
                    var hit = 0
                    for a in 0..<ss {
                        for b in 0..<ss {
                            let x = Double(i) - 0.5 + (Double(a) + 0.5) / Double(ss)
                            let y = Double(j) - 0.5 + (Double(b) + 0.5) / Double(ss)
                            guard let (px, py) = pixelToPlane(x, y) else { continue }
                            if crosses.contains(where: { $0.contains(px, py) }) { hit += 1 }
                        }
                    }
                    let f = Double(hit) / Double(ss * ss)
                    // A gentle brightness gradient across the image, like real lighting.
                    let shade = 1 - 0.15 * Double(i) / Double(width)
                    img[j * width + i] = (matLuma + (tapeLuma - matLuma) * f) * shade
                }
            }
        }
        if blurRadius > 0 {
            var out = img
            let r = blurRadius
            for (rx0, ry0, rx1, ry1) in regions {
                for j in max(r, ry0)...min(height - 1 - r, ry1) {
                    for i in max(r, rx0)...min(width - 1 - r, rx1) {
                        var s = 0.0
                        for dy in -r...r { for dx in -r...r { s += img[(j + dy) * width + i + dx] } }
                        out[j * width + i] = s / Double((2 * r + 1) * (2 * r + 1))
                    }
                }
            }
            img = out
        }
        var rng = FixtureRNG(seed: seed)
        return img.map { v in
            let n = noiseSigma > 0 ? rng.gaussian() * noiseSigma : 0
            return UInt8(max(0, min(255, (v + n).rounded())))
        }
    }
}
