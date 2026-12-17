import AppKit
import PuttCore

/// Textures made in code (SPEC.md Phase 2: generated or CC0, nothing from another product).
/// All are made once and cached.
@MainActor
enum Textures {
    // MARK: Noise

    /// Tileable value noise on a `period`-cell lattice, 0…1.
    private struct Noise {
        let period: Int
        let seed: UInt64
        func hash(_ x: Int, _ y: Int) -> Double {
            var h = UInt64(truncatingIfNeeded: ((x % period) + period) % period) &* 0x9E37_79B9_7F4A_7C15
            h ^= UInt64(truncatingIfNeeded: ((y % period) + period) % period) &* 0xC2B2_AE3D_27D4_EB4F
            h ^= seed
            h = (h ^ (h >> 31)) &* 0xBF58_476D_1CE4_E5B9
            h ^= h >> 29
            return Double(h & 0xFFFF) / 65535
        }
        func value(_ x: Double, _ y: Double) -> Double {
            let xi = Int(floor(x)), yi = Int(floor(y))
            let fx = x - floor(x), fy = y - floor(y)
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
            return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
        }
    }

    private static func cgImage(_ w: Int, _ h: Int, _ px: [UInt8]) -> CGImage {
        let provider = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    // MARK: Grass

    private static var grassCache: (CGImage, CGImage)?

    /// Close-mown turf: albedo and a matching normal map, one tile = 1 m.
    static func grass() -> (albedo: CGImage, normal: CGImage) {
        if let c = grassCache { return c }
        let n = 512
        let realistic = Scenery.realistic
        let fine = Noise(period: 256, seed: 11), mid = Noise(period: 16, seed: 23), coarse = Noise(period: 4, seed: 37)
        var hgt = [Double](repeating: 0, count: n * n)
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let u = Double(x) / Double(n), v = Double(y) / Double(n)
                // Blades: fine noise stretched a little in one direction, plus pixel grain.
                let blade = fine.value(u * 256, v * 128 + u * 40)
                let grain = fine.hash(x * 7 + 3, y * 13 + 5)
                let m = mid.value(u * 16, v * 16)
                let c = coarse.value(u * 4, v * 4)
                let t = 0.5 * blade + 0.08 * grain + 0.25 * m + 0.17 * c
                hgt[y * n + x] = 0.85 * blade + 0.15 * grain
                // Turf greens: darker blue-green to lighter yellow-green. The realistic look's
                // palette is less saturated, nearer real bentgrass under sun.
                let r = realistic ? 0.35 + 0.14 * t + 0.05 * (c - 0.5) : 0.16 + 0.12 * t + 0.04 * (c - 0.5)
                let g = realistic ? 0.49 + 0.17 * t : 0.36 + 0.20 * t
                let b = realistic ? 0.19 + 0.07 * t : 0.11 + 0.06 * t
                let i = (y * n + x) * 4
                px[i] = UInt8(max(0, min(255, r * 255)))
                px[i + 1] = UInt8(max(0, min(255, g * 255)))
                px[i + 2] = UInt8(max(0, min(255, b * 255)))
            }
        }
        var nm = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let dx = hgt[y * n + (x + 1) % n] - hgt[y * n + (x + n - 1) % n]
                let dy = hgt[((y + 1) % n) * n + x] - hgt[((y + n - 1) % n) * n + x]
                let s = 1.6
                var vx = -dx * s, vy = -dy * s, vz = 1.0
                let l = (vx * vx + vy * vy + vz * vz).squareRoot()
                vx /= l; vy /= l; vz /= l
                let i = (y * n + x) * 4
                nm[i] = UInt8((vx * 0.5 + 0.5) * 255)
                nm[i + 1] = UInt8((vy * 0.5 + 0.5) * 255)
                nm[i + 2] = UInt8((vz * 0.5 + 0.5) * 255)
            }
        }
        let out = (cgImage(n, n, px), cgImage(n, n, nm))
        grassCache = out
        return out
    }

    // MARK: Ball

    private static var dimpleCache: CGImage?

    /// Normal map for the ball's dimples (equirectangular, about 330 dimples).
    static func ballDimples() -> CGImage {
        if let c = dimpleCache { return c }
        let w = 512, h = 256
        // Dimple centers: Fibonacci sphere.
        let count = 332
        var centers: [(Double, Double, Double)] = []
        let golden = Double.pi * (3 - 5.0.squareRoot())
        for i in 0..<count {
            let y = 1 - 2 * (Double(i) + 0.5) / Double(count)
            let r = (1 - y * y).squareRoot()
            let th = golden * Double(i)
            centers.append((r * cos(th), y, r * sin(th)))
        }
        let dimpleAngle = 0.105   // angular radius, radians
        var depth = [Double](repeating: 0, count: w * h)
        for py in 0..<h {
            let lat = Double.pi / 2 - Double.pi * (Double(py) + 0.5) / Double(h)
            for pxi in 0..<w {
                let lon = 2 * Double.pi * (Double(pxi) + 0.5) / Double(w)
                let p = (cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
                var best = 0.0
                for c in centers {
                    let d = p.0 * c.0 + p.1 * c.1 + p.2 * c.2
                    if d > best { best = d }
                }
                let ang = acos(min(1, best))
                if ang < dimpleAngle { let q = ang / dimpleAngle; depth[py * w + pxi] = -(1 - q * q) }
            }
        }
        var nm = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let dx = depth[y * w + (x + 1) % w] - depth[y * w + (x + w - 1) % w]
                let dy = depth[min(h - 1, y + 1) * w + x] - depth[max(0, y - 1) * w + x]
                let s = 0.9
                var vx = -dx * s, vy = -dy * s, vz = 1.0
                let l = (vx * vx + vy * vy + vz * vz).squareRoot()
                vx /= l; vy /= l; vz /= l
                let i = (y * w + x) * 4
                nm[i] = UInt8((vx * 0.5 + 0.5) * 255)
                nm[i + 1] = UInt8((vy * 0.5 + 0.5) * 255)
                nm[i + 2] = UInt8((vz * 0.5 + 0.5) * 255)
            }
        }
        let img = cgImage(w, h, nm)
        dimpleCache = img
        return img
    }

    // MARK: Cup, sky, trees

    /// The hole seen from above: dirt edge, white liner a little way down, dark depth.
    static func cupDecal() -> NSImage {
        image(256, 256) { c in
            let center = CGPoint(x: 128, y: 128)
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [NSColor(white: 0.01, alpha: 1).cgColor, NSColor(white: 0.05, alpha: 1).cgColor,
                                        NSColor(white: 0.12, alpha: 1).cgColor] as CFArray,
                               locations: [0, 0.6, 1])!
            c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: 128, options: [])
            // Liner band (white), offset toward the far side as you'd see it looking in.
            c.setStrokeColor(NSColor(white: 0.93, alpha: 1).cgColor)
            c.setLineWidth(14)
            c.strokeEllipse(in: CGRect(x: 18, y: 26, width: 220, height: 212))
            // Cut edge: soil.
            c.setStrokeColor(NSColor(calibratedRed: 0.24, green: 0.17, blue: 0.10, alpha: 1).cgColor)
            c.setLineWidth(8)
            c.strokeEllipse(in: CGRect(x: 4, y: 4, width: 248, height: 248))
        }
    }

    /// Sky for the background and the image-based light: zenith blue to a hazy horizon, ground below.
    static func sky() -> NSImage {
        image(64, 256) { c in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [NSColor(calibratedRed: 0.20, green: 0.30, blue: 0.18, alpha: 1).cgColor,
                                        NSColor(calibratedRed: 0.36, green: 0.44, blue: 0.30, alpha: 1).cgColor,
                                        NSColor(calibratedRed: 0.86, green: 0.91, blue: 0.95, alpha: 1).cgColor,
                                        NSColor(calibratedRed: 0.55, green: 0.72, blue: 0.92, alpha: 1).cgColor,
                                        NSColor(calibratedRed: 0.28, green: 0.50, blue: 0.86, alpha: 1).cgColor] as CFArray,
                               locations: [0, 0.48, 0.52, 0.7, 1])!
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 256), options: [])
        }
    }

    /// A ring of tree tops for the horizon: rounded crowns of different sizes and greens,
    /// transparent above the canopy. Tiles horizontally. (Build 38's noise outline looked like
    /// jagged mountains.)
    static func treeLine() -> NSImage {
        let w = 2048, h = 256
        var rng = SplitMix64(seed: 77)
        func rnd() -> Double { Double(rng.next() % 1_000_000) / 1_000_000 }
        // Crowns: (center x, crown center height from the bottom, radius, shade).
        var crowns: [(Double, Double, Double, Double)] = []
        var x = 0.0
        while x < Double(w) {
            let r = 18 + 34 * rnd()
            crowns.append((x, 70 + 90 * rnd(), r, 0.75 + 0.5 * rnd()))
            x += r * (0.7 + 0.5 * rnd())
        }
        let leaf = Noise(period: 512, seed: 9)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for xi in 0..<w {
            for yi in 0..<h {
                let yUp = Double(h - 1 - yi)  // height above the image bottom
                var best: (d: Double, shade: Double, depth: Double)? = nil
                for c in crowns {
                    // Wrap around so the strip tiles.
                    var dx = abs(Double(xi) - c.0)
                    dx = min(dx, Double(w) - dx)
                    if dx > c.2 { continue }
                    let top = c.1 + (c.2 * c.2 - dx * dx).squareRoot()
                    if yUp <= top {
                        let depth = (top - yUp) / c.2
                        if best == nil || c.1 > best!.depth { best = (top - yUp, c.3, c.1) }
                        _ = depth
                    }
                }
                guard let b = best else { continue }
                let a = min(1, b.d / 2)
                let n = leaf.value(Double(xi) / 4, Double(yi) / 4)
                let light = min(1.2, 0.55 + 0.35 * n + 0.25 * max(0, 1 - b.d / 40)) * b.shade
                let i = (yi * w + xi) * 4
                px[i] = UInt8(max(0, min(255, (0.09 * light) * 255 * a)))
                px[i + 1] = UInt8(max(0, min(255, (0.22 * light + 0.02) * 255 * a)))
                px[i + 2] = UInt8(max(0, min(255, (0.08 * light) * 255 * a)))
                px[i + 3] = UInt8(a * 255)
            }
        }
        return NSImage(cgImage: cgImage(w, h, px), size: NSSize(width: w, height: h))
    }

    /// One period of the slope grid's dots: a small white dot filling the strip's width (it rides
    /// inside the red line), the rest clear. 1 px ≈ 1 mm: 18 mm strip, 120 mm period.
    static func dot(color: NSColor) -> NSImage {
        image(120, 18) { c in
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: CGRect(x: 2, y: 2, width: 14, height: 14))
        }
    }

    static func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> NSImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx)
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: w, height: h))
    }

    /// Collar and rough as a tint over the terrain's extent (multiply); a faint mottle on the green.
    /// Green frame `lo`…`hi` maps to the whole image; image row 0 is `hi.y` (texture v = 0 at the top).
    static func overlay(for green: Green, lo: Vec2, hi: Vec2, stripeAngleRad: Double, pixelsPerM: Double = 48,
                        realistic: Bool = false, realTurf: Bool = false) -> NSImage {
        let w = Int(((hi.x - lo.x) * pixelsPerM).rounded(.up)), h = Int(((hi.y - lo.y) * pixelsPerM).rounded(.up))
        return image(max(w, 2), max(h, 2)) { c in
            func pt(_ p: Vec2) -> CGPoint { CGPoint(x: (p.x - lo.x) * pixelsPerM, y: (p.y - lo.y) * pixelsPerM) }
            let path = CGMutablePath()
            if let f = green.outline.first {
                path.move(to: pt(f))
                for p in green.outline.dropFirst() { path.addLine(to: pt(p)) }
                path.closeSubpath()
            }
            // Rough.
            // (Realistic: matches the middle of the rolling ground's variation, so the two meet quietly.)
            // (Real turf: the rough's own photo carries its color, so no tint.)
            c.setFillColor(realTurf ? NSColor.white.cgColor : realistic ? NSColor(calibratedRed: 0.76, green: 0.76, blue: 0.70, alpha: 1).cgColor
                                     : NSColor(calibratedRed: 0.60, green: 0.74, blue: 0.42, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            // Collar: about 0.9 m of fringe around the green, slightly softer edge.
            c.setStrokeColor(realistic ? NSColor(calibratedRed: 0.88, green: 0.92, blue: 0.78, alpha: 1).cgColor
                                       : NSColor(calibratedRed: 0.80, green: 0.90, blue: 0.64, alpha: 1).cgColor)
            c.setLineJoin(.round)
            c.setLineWidth(CGFloat(1.8 * pixelsPerM))
            c.addPath(path)
            c.strokePath()
            // Green: no mowing stripes (owner: greens don't have them, fairways do). Just a
            // faint, broad mottle so the turf's tiling doesn't show, clipped to the green.
            c.setFillColor(NSColor(white: 1, alpha: 1).cgColor)
            c.addPath(path)
            c.fillPath()
            c.saveGState()
            c.addPath(path)
            c.clip()
            var rng = SplitMix64(seed: (green.seed ?? 5) &+ UInt64(stripeAngleRad * 1000))
            func rnd() -> CGFloat { CGFloat(rng.next() % 10_000) / 10_000 }
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            for _ in 0..<Int(Double(w * h) / (pixelsPerM * pixelsPerM) / 6) + 8 {
                let cx = rnd() * CGFloat(w), cy = rnd() * CGFloat(h)
                let r = CGFloat(pixelsPerM) * (1.5 + 3 * rnd())
                let shade = 0.93 + 0.05 * rnd()
                let tint = NSColor(calibratedRed: shade, green: min(1, shade + 0.02), blue: shade, alpha: 0.5).cgColor
                let clear = NSColor(calibratedRed: shade, green: shade, blue: shade, alpha: 0).cgColor
                if let gr = CGGradient(colorsSpace: space, colors: [tint, clear] as CFArray, locations: [0, 1]) {
                    c.drawRadialGradient(gr, startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                                         endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: [])
                }
            }
            c.restoreGState()
            // A thin cut line where green meets collar.
            c.setStrokeColor(NSColor(calibratedRed: 0.92, green: 0.96, blue: 0.86, alpha: 1).cgColor)
            c.setLineWidth(2)
            c.addPath(path)
            c.strokePath()
        }
    }
}
