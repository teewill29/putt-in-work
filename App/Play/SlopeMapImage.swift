import CoreGraphics
import Foundation
import PuttCore

/// Colors a `SlopeMap` as a heat map: flat blue-green through yellow to red on steep slopes.
enum SlopeMapImage {
    /// Slope (percent) → color stops, the same steps the TV's slope grid uses.
    static let stops: [(percent: Double, r: Double, g: Double, b: Double)] = [
        (0, 0.10, 0.45, 0.75), (1, 0.15, 0.70, 0.45), (2, 0.85, 0.85, 0.20), (3, 0.98, 0.55, 0.12), (4.5, 0.90, 0.18, 0.15)]

    static func color(_ pct: Double) -> (Double, Double, Double) {
        guard pct > stops[0].percent else { return (stops[0].r, stops[0].g, stops[0].b) }
        for k in 1..<stops.count where pct <= stops[k].percent {
            let a = stops[k - 1], b = stops[k]
            let f: Double = (pct - a.percent) / (b.percent - a.percent)
            return (a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f)
        }
        let l = stops[stops.count - 1]
        return (l.r, l.g, l.b)
    }

    static func make(_ m: SlopeMap) -> CGImage? {
        let n = m.size
        var px = [UInt8](repeating: 0, count: n * n * 4)
        for (i, v) in m.percent.enumerated() {
            guard let v else { continue }
            let (r, g, b) = color(v)
            px[i * 4] = UInt8(max(0, min(255, r * 255)))
            px[i * 4 + 1] = UInt8(max(0, min(255, g * 255)))
            px[i * 4 + 2] = UInt8(max(0, min(255, b * 255)))
            px[i * 4 + 3] = 235
        }
        // Premultiply for the context's alpha format.
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] < 255 {
            let a = Double(px[i + 3]) / 255
            px[i] = UInt8(Double(px[i]) * a); px[i + 1] = UInt8(Double(px[i + 1]) * a); px[i + 2] = UInt8(Double(px[i + 2]) * a)
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
