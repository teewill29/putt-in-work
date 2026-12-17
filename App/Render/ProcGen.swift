import Foundation

/// Scenery pictures made in code (SPEC.md: generated or CC0, nothing from another product):
/// sky with clouds, distant hills, a tree line, single trees for crossed cards, fescue tufts,
/// sand and large-scale ground variation. Foundation only, so they can be previewed on Linux
/// (`swiftc ProcGen.swift` plus a small main that writes the buffers out).
struct PixelImage {
    let width: Int
    let height: Int
    /// RGBA, 8 bits each, premultiplied alpha, row 0 at the top.
    var rgba: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        rgba = [UInt8](repeating: 0, count: width * height * 4)
    }

    /// Paints `color` (straight alpha `a`) over the pixel.
    @inline(__always)
    mutating func blend(_ x: Int, _ y: Int, _ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        guard x >= 0, y >= 0, x < width, y < height, a > 0 else { return }
        let i = (y * width + x) * 4
        let aa = min(1, a)
        let inv = 1 - aa
        rgba[i] = UInt8(max(0, min(255, (r * aa * 255) + Double(rgba[i]) * inv)))
        rgba[i + 1] = UInt8(max(0, min(255, (g * aa * 255) + Double(rgba[i + 1]) * inv)))
        rgba[i + 2] = UInt8(max(0, min(255, (b * aa * 255) + Double(rgba[i + 2]) * inv)))
        rgba[i + 3] = UInt8(max(0, min(255, aa * 255 + Double(rgba[i + 3]) * inv)))
    }

    @inline(__always)
    mutating func set(_ x: Int, _ y: Int, _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        let i = (y * width + x) * 4
        rgba[i] = UInt8(max(0, min(255, r * a * 255)))
        rgba[i + 1] = UInt8(max(0, min(255, g * a * 255)))
        rgba[i + 2] = UInt8(max(0, min(255, b * a * 255)))
        rgba[i + 3] = UInt8(max(0, min(255, a * 255)))
    }
}

enum ProcGen {
    // MARK: Noise

    /// Value noise; `period` > 0 makes it tile every `period` lattice cells in x (and y).
    struct Noise {
        var seed: UInt64
        var period = 0

        @inline(__always)
        func hash(_ x: Int, _ y: Int) -> Double {
            var xx = x, yy = y
            if period > 0 { xx = ((x % period) + period) % period; yy = ((y % period) + period) % period }
            var h = UInt64(bitPattern: Int64(xx)) &* 0x9E37_79B9_7F4A_7C15
            h ^= UInt64(bitPattern: Int64(yy)) &* 0xC2B2_AE3D_27D4_EB4F
            h ^= seed &* 0x1656_67B1_9E37_79F9
            h = (h ^ (h >> 31)) &* 0xBF58_476D_1CE4_E5B9
            h ^= h >> 29
            return Double(h & 0xFFFF) / 65535
        }

        @inline(__always)
        func value(_ x: Double, _ y: Double) -> Double {
            let fx0 = x.rounded(.down), fy0 = y.rounded(.down)
            let xi = Int(fx0), yi = Int(fy0)
            let fx = x - fx0, fy = y - fy0
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
            let top = a + (b - a) * sx, bottom = c + (d - c) * sx
            return top + (bottom - top) * sy
        }

        /// Fractal sum, 0…1 (about 0.5 on average). With a period, each octave's period doubles too.
        func fbm(_ x: Double, _ y: Double, octaves: Int) -> Double {
            var sum = 0.0, amp = 0.5, total = 0.0, f = 1.0
            var n = self
            for o in 0..<octaves {
                n.seed = seed &+ UInt64(o) &* 977
                n.period = period > 0 ? period << o : 0
                sum += amp * n.value(x * f, y * f)
                total += amp
                amp *= 0.5
                f *= 2
            }
            return sum / total
        }
    }

    struct RNG {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func uniform(_ a: Double, _ b: Double) -> Double { a + (b - a) * Double(next() >> 11) / Double(1 << 53) }
    }

    @inline(__always) static func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = max(0, min(1, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    @inline(__always) static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> (Double, Double, Double) {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    // MARK: Sky

    /// Colors shared by the sky and the fog, so the distance hazes into the horizon.
    static let horizon = (0.80, 0.86, 0.92)
    static let zenith = (0.22, 0.44, 0.80)

    /// Equirectangular sky (2:1), row 0 the zenith: deep blue overhead to a pale hazy horizon,
    /// fair-weather cumulus on a cloud layer seen in perspective (small and hazy near the horizon),
    /// lit from `sun` (unit vector, y up), a soft glow around the sun. Below the horizon: haze.
    static func sky(width w: Int, height h: Int, sun: (Double, Double, Double), seed: UInt64 = 5) -> PixelImage {
        var img = PixelImage(width: w, height: h)
        let clouds = Noise(seed: seed)
        let detail = Noise(seed: seed &+ 99)
        // The sun's direction across the cloud layer, for shading (cloud thicker toward the sun = shadow side).
        let sl = max(1e-6, (sun.0 * sun.0 + sun.2 * sun.2).squareRoot())
        let sunPlane = (sun.0 / sl, sun.2 / sl)
        for j in 0..<h {
            let lat = Double.pi / 2 - Double.pi * (Double(j) + 0.5) / Double(h)
            let sinLat = sin(lat), cosLat = cos(lat)
            for i in 0..<w {
                let lon = 2 * Double.pi * (Double(i) + 0.5) / Double(w) - Double.pi
                let d = (cosLat * sin(lon), sinLat, -cosLat * cos(lon))
                if lat < 0 {
                    // Below the horizon (hidden by the ground; it shows through gaps): haze to a grey-green.
                    let t = smooth(0, 0.25, -lat)
                    let c = mix(horizon, (0.50, 0.57, 0.50), t)
                    img.set(i, j, c.0, c.1, c.2)
                    continue
                }
                // Sky: pale at the horizon, deeper overhead.
                let t = pow(min(1, lat / (Double.pi / 2)), 0.5)
                var c = mix(horizon, zenith, t)
                // Sun glow.
                let cosSun = max(0, d.0 * sun.0 + d.1 * sun.1 + d.2 * sun.2)
                let glow = 0.25 * pow(cosSun, 8) + 0.6 * pow(cosSun, 300)
                c = (min(1, c.0 + glow), min(1, c.1 + glow * 0.95), min(1, c.2 + glow * 0.8))
                // Clouds on a layer 1 unit up: where this ray meets it.
                if lat > 0.012 {
                    let k = 1 / max(sinLat, 0.012)
                    let px = d.0 * k * 1.1, pz = d.2 * k * 1.1
                    var dens = clouds.fbm(px, pz, octaves: 5)
                    dens += 0.12 * (detail.fbm(px * 6, pz * 6, octaves: 2) - 0.5) * smooth(0.05, 0.3, lat)
                    var cover = smooth(0.52, 0.72, dens)
                    // Far clouds thin out into the haze.
                    cover *= smooth(0.03, 0.22, lat)
                    if cover > 0 {
                        let ahead = clouds.fbm(px + sunPlane.0 * 0.06, pz + sunPlane.1 * 0.06, octaves: 4)
                        let lit = max(0, min(1, 0.62 + (dens - ahead) * 7))
                        let thick = smooth(0.6, 0.95, dens)
                        var cc = mix((0.62, 0.66, 0.73), (1.0, 0.99, 0.97), lit * (1 - 0.35 * thick))
                        // Silver lining toward the sun.
                        cc = (min(1, cc.0 + glow * 0.5), min(1, cc.1 + glow * 0.5), min(1, cc.2 + glow * 0.45))
                        // Distant clouds take the horizon's haze.
                        let haze = 1 - smooth(0.02, 0.35, lat)
                        cc = mix(cc, horizon, haze * 0.55)
                        c = mix(c, cc, cover)
                    }
                }
                img.set(i, j, c.0, c.1, c.2)
            }
        }
        return img
    }

    // MARK: Hills

    /// Distant hills for a cylinder around everything (tiles in x): two ridgelines, the far one
    /// paler and bluer, both fading toward the haze at their feet. Transparent above.
    static func hills(width w: Int, height h: Int, seed: UInt64 = 21) -> PixelImage {
        var img = PixelImage(width: w, height: h)
        let layers: [(base: Double, amp: Double, freq: Int, col: (Double, Double, Double), seed: UInt64)] = [
            (0.30, 0.42, 6, (0.62, 0.70, 0.76), seed),
            (0.18, 0.30, 9, (0.47, 0.57, 0.55), seed &+ 7),
        ]
        for layer in layers {
            let n = Noise(seed: layer.seed, period: layer.freq)
            let tex = Noise(seed: layer.seed &+ 3, period: 256)
            for i in 0..<w {
                let x = Double(i) / Double(w) * Double(layer.freq)
                let ridge = layer.base + layer.amp * n.fbm(x, 0.5, octaves: 5)
                let top = Int(Double(h) * (1 - ridge))
                guard top < h else { continue }
                for j in max(0, top)..<h {
                    let below = Double(j - top) / Double(h)
                    let v = 0.92 + 0.12 * tex.fbm(Double(i) / Double(w) * 256, Double(j) / 8, octaves: 3)
                    // Feet in the haze.
                    let c = mix((layer.col.0 * v, layer.col.1 * v, layer.col.2 * v), horizon, smooth(0.1, 0.6, below) * 0.5)
                    let edge = min(1, Double(j - top) + 0.5)
                    img.blend(i, j, c.0, c.1, c.2, edge)
                }
            }
        }
        return img
    }

    // MARK: Foliage

    /// A lit clump of leaves: a disc of radius `r` at (cx, cy) whose edge is broken up by the leaf
    /// noise, shaded like a sphere lit from `light` (screen x right, y up, z out), darker inside
    /// the crown (`occlusion` 0…1) and tinted by `color`. Painted over what's there.
    static func clump(_ img: inout PixelImage, cx: Double, cy: Double, r: Double, color: (Double, Double, Double),
                      occlusion: Double, leaf: Noise, leafScale: Double, light: (Double, Double, Double) = (-0.55, 0.65, 0.52),
                      wrapX: Bool = false) {
        let x0 = Int((cx - r * 1.25).rounded(.down)), x1 = Int((cx + r * 1.25).rounded(.up))
        let y0 = max(0, Int((cy - r * 1.25).rounded(.down))), y1 = min(img.height - 1, Int((cy + r * 1.25).rounded(.up)))
        guard y0 <= y1 else { return }
        for yy in y0...y1 {
            for xx0 in x0...x1 {
                var xx = xx0
                if wrapX { xx = ((xx0 % img.width) + img.width) % img.width } else if xx < 0 || xx >= img.width { continue }
                let dx = (Double(xx0) + 0.5 - cx) / r, dy = (cy - Double(yy) - 0.5) / r
                let d2 = dx * dx + dy * dy
                // Leafy edge: the noise eats into the disc near its rim.
                let ln = leaf.value(Double(xx0) / leafScale, Double(yy) / leafScale)
                let ln2 = leaf.value(Double(xx0) / (leafScale * 0.4) + 50, Double(yy) / (leafScale * 0.4))
                let edgeR = 0.78 + 0.32 * ln + 0.12 * ln2
                guard d2 < edgeR * edgeR else { continue }
                let dz = max(0, 1 - d2).squareRoot()
                let ndl = max(0, dx * light.0 + dy * light.1 + dz * light.2)
                // Little leaves: speckle the shading.
                let speck = 0.75 + 0.5 * ln2
                let shade = (0.32 + 0.85 * ndl) * speck * (1 - 0.55 * occlusion)
                let a = min(1, (edgeR - d2.squareRoot()) * r * 0.9 + 0.2)
                img.blend(xx, yy, color.0 * shade, color.1 * shade, color.2 * shade, a)
            }
        }
    }

    /// A tapered trunk or branch from (x0, y0) to (x1, y1), widths w0 → w1, bark-lit from the left.
    static func limb(_ img: inout PixelImage, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ w0: Double, _ w1: Double,
                     bark: (Double, Double, Double), noise: Noise) {
        let len = ((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0)).squareRoot()
        guard len > 0.5 else { return }
        let steps = Int(len * 1.5) + 1
        let nx = -(y1 - y0) / len, ny = (x1 - x0) / len
        for s in 0...steps {
            let t = Double(s) / Double(steps)
            let cx = x0 + (x1 - x0) * t, cy = y0 + (y1 - y0) * t
            let half = (w0 + (w1 - w0) * t) / 2
            let n = Int(half.rounded(.up)) + 1
            for k in -n...n {
                let off = Double(k)
                guard abs(off) <= half + 0.5 else { continue }
                let px = cx + nx * off, py = cy + ny * off
                let across = off / max(half, 0.5)   // −1 left … 1 right
                let lit = 0.55 + 0.45 * max(0, -across) - 0.25 * max(0, across)
                let grain = 0.8 + 0.4 * noise.value(px / 2.5, py / 9)
                let a = min(1, half + 0.5 - abs(off))
                img.blend(Int(px), Int(py), bark.0 * lit * grain, bark.1 * lit * grain, bark.2 * lit * grain, a)
            }
        }
    }

    enum TreeKind: Int, CaseIterable { case oak, elm, pine, birch }

    /// One tree on a transparent card (width:height 1:2), trunk at the bottom middle.
    static func tree(_ kind: TreeKind, width w: Int = 512, height h: Int = 1024, seed: UInt64) -> PixelImage {
        var img = PixelImage(width: w, height: h)
        var rng = RNG(state: seed &* 31 &+ UInt64(kind.rawValue))
        let leaf = Noise(seed: seed &+ 5)
        let barkNoise = Noise(seed: seed &+ 9)
        let W = Double(w), H = Double(h)
        let baseX = W / 2, baseY = H - 2
        switch kind {
        case .pine:
            let bark = (0.30, 0.22, 0.16)
            limb(&img, baseX, baseY, baseX, H * 0.06, W * 0.045, W * 0.01, bark: bark, noise: barkNoise)
            // Tiers of drooping boughs, widest low down.
            let tiers = 15
            for k in 0..<tiers {
                let f = Double(k) / Double(tiers - 1)          // 0 bottom … 1 top
                let y = H * (0.80 - 0.74 * f)
                let half = W * (0.44 * (1 - f) + 0.05)
                let col = (0.10 + 0.04 * rng.uniform(0, 1), 0.24 + 0.05 * rng.uniform(0, 1), 0.15 + 0.03 * rng.uniform(0, 1))
                let count = Int(6 + 14 * (1 - f))
                for c in 0..<count {
                    let u = (Double(c) + rng.uniform(0, 1)) / Double(count) * 2 - 1     // −1 … 1 across
                    let cx = baseX + u * half
                    let cy = y + abs(u) * half * 0.35 + rng.uniform(-6, 6)
                    let r = W * (0.05 + 0.035 * (1 - abs(u))) * (0.8 + 0.4 * (1 - f))
                    clump(&img, cx: cx, cy: cy, r: r, color: col, occlusion: 0.35 * (1 - abs(u)) + 0.25 * (1 - f),
                          leaf: leaf, leafScale: 3.2)
                }
            }
        case .oak, .elm, .birch:
            let bark: (Double, Double, Double) = kind == .birch ? (0.82, 0.80, 0.74) : (0.33, 0.26, 0.19)
            let crownTop = H * (kind == .elm ? 0.03 : 0.08)
            let crownBottom = H * (kind == .oak ? 0.70 : (kind == .elm ? 0.70 : 0.76))
            let crownHalf = W * (kind == .oak ? 0.47 : (kind == .elm ? 0.36 : 0.30))
            let crownCY = (crownTop + crownBottom) / 2, crownRY = (crownBottom - crownTop) / 2
            // Trunk and the main limbs reaching into the crown.
            let trunkW = W * (kind == .birch ? 0.04 : 0.075)
            let fork = crownBottom + (H - crownBottom) * 0.1
            limb(&img, baseX, baseY, baseX + rng.uniform(-8, 8), fork, trunkW, trunkW * 0.8, bark: bark, noise: barkNoise)
            for _ in 0..<5 {
                let ex = baseX + rng.uniform(-0.8, 0.8) * crownHalf
                let ey = crownCY + rng.uniform(-0.6, 0.3) * crownRY
                limb(&img, baseX, fork, ex, ey, trunkW * 0.55, trunkW * 0.12, bark: bark, noise: barkNoise)
            }
            // Leaf clumps, back to front: dark inner ones first, lit outer ones over them.
            let base: (Double, Double, Double) = kind == .birch ? (0.30, 0.45, 0.16) : (kind == .elm ? (0.20, 0.36, 0.13) : (0.22, 0.38, 0.12))
            let count = kind == .oak ? 330 : 260
            var clumps: [(x: Double, y: Double, r: Double, depth: Double)] = []
            for _ in 0..<count {
                // A point in the crown's ellipse, its "depth" = how far out from the middle.
                var ux = 0.0, uy = 0.0
                repeat { ux = rng.uniform(-1, 1); uy = rng.uniform(-1, 1) } while ux * ux + uy * uy > 1
                // Lumpy outline: a few big lobes.
                let lobes = 1 + 0.12 * sin(atan2(uy, ux) * 5 + Double(seed % 7))
                let cx = baseX + ux * crownHalf * 0.85 * lobes
                let cy = crownCY + uy * crownRY * 0.85 * lobes
                let r = W * rng.uniform(0.04, 0.075)
                clumps.append((cx, cy, r, (ux * ux + uy * uy).squareRoot()))
            }
            clumps.sort { $0.depth < $1.depth }
            for c in clumps {
                let tint = rng.uniform(0.85, 1.12)
                let col = (base.0 * tint, base.1 * tint, base.2 * (0.9 + 0.2 * rng.uniform(0, 1)))
                // Lower and inner clumps sit in the crown's own shade.
                let low = max(0, (c.y - crownCY) / crownRY)
                clump(&img, cx: c.x, cy: c.y, r: c.r, color: col, occlusion: 0.65 * (1 - c.depth) + 0.3 * low,
                      leaf: leaf, leafScale: 3.6)
            }
        }
        return img
    }

    /// A tree line for a cylinder around everything (tiles in x): rows of crowns, the far rows
    /// paler, a few pines, trunks showing under the near ones. Transparent above the canopy.
    static func treeLine(width w: Int, height h: Int, seed: UInt64 = 77) -> PixelImage {
        var img = PixelImage(width: w, height: h)
        var rng = RNG(state: seed)
        let leaf = Noise(seed: seed &+ 1, period: 4096)
        let barkNoise = Noise(seed: seed &+ 2)
        let W = Double(w), H = Double(h)
        // Rows from the back (hazier, smaller) to the front.
        for row in 0..<3 {
            let haze = [0.45, 0.22, 0.0][row]
            let scale = [0.55, 0.78, 1.0][row]
            let ground = H - [26.0, 16.0, 4.0][row]
            var x = rng.uniform(0, 40)
            while x < W {
                let treeH = H * rng.uniform(0.45, 0.92) * scale
                let isPine = rng.uniform(0, 1) < 0.2
                let half = treeH * (isPine ? 0.18 : rng.uniform(0.26, 0.36))
                let baseCol: (Double, Double, Double) = isPine ? (0.11, 0.24, 0.15) : (0.20 + rng.uniform(-0.03, 0.04), 0.35 + rng.uniform(-0.04, 0.05), 0.13)
                let col = mix(baseCol, (0.56, 0.64, 0.66), haze)
                if row == 2 {
                    limb(&img, x, ground, x + rng.uniform(-3, 3), ground - treeH * 0.45, half * 0.14, half * 0.08,
                         bark: (0.28, 0.22, 0.17), noise: barkNoise)
                }
                if isPine {
                    let tiers = 9
                    for k in 0..<tiers {
                        let f = Double(k) / Double(tiers - 1)
                        let y = ground - treeH * (0.18 + 0.78 * f)
                        let hw = half * (1 - f) + 3
                        for c in 0..<5 {
                            let u = Double(c) / 4 * 2 - 1
                            clump(&img, cx: x + u * hw, cy: y + abs(u) * hw * 0.3, r: max(3, hw * 0.45), color: col,
                                  occlusion: 0.3, leaf: leaf, leafScale: 2.5, wrapX: true)
                        }
                    }
                } else {
                    let crownBottom = ground - treeH * 0.35, crownTop = ground - treeH
                    let cy = (crownBottom + crownTop) / 2, ry = (crownBottom - crownTop) / 2
                    let n = Int(10 + treeH / 12)
                    var cl: [(Double, Double, Double, Double)] = []
                    for _ in 0..<n {
                        var ux = 0.0, uy = 0.0
                        repeat { ux = rng.uniform(-1, 1); uy = rng.uniform(-1, 1) } while ux * ux + uy * uy > 1
                        cl.append((x + ux * half * 0.8, cy + uy * ry * 0.8, half * rng.uniform(0.28, 0.45), (ux * ux + uy * uy).squareRoot()))
                    }
                    cl.sort { $0.3 < $1.3 }
                    for c in cl {
                        clump(&img, cx: c.0, cy: c.1, r: c.2, color: col, occlusion: 0.5 * (1 - c.3) + 0.2 * max(0, (c.1 - cy) / ry),
                              leaf: leaf, leafScale: 2.8, wrapX: true)
                    }
                }
                x += half * rng.uniform(0.9, 1.6)
            }
        }
        // Undergrowth along the bottom so no sky shows under the trees.
        for i in 0..<w {
            let top = H - 18 - 10 * leaf.fbm(Double(i) / 30, 3, octaves: 3)
            for j in Int(top)..<h {
                let v = 0.7 + 0.3 * leaf.value(Double(i) / 3, Double(j) / 3)
                img.blend(i, j, 0.12 * v, 0.22 * v, 0.10 * v, min(1, Double(j) - top + 0.5))
            }
        }
        return img
    }

    // MARK: Ground

    /// A clump of fescue on a transparent card: thin blades fanning up from the bottom middle,
    /// straw-tipped, darker at the base.
    static func tuft(width w: Int = 256, height h: Int = 256, seed: UInt64 = 3) -> PixelImage {
        var img = PixelImage(width: w, height: h)
        var rng = RNG(state: seed)
        let W = Double(w), H = Double(h)
        for _ in 0..<150 {
            let lean = rng.uniform(-0.9, 0.9)
            let len = H * rng.uniform(0.45, 0.98)
            let bend = rng.uniform(0.1, 0.5) * (lean >= 0 ? 1 : -1)
            let x0 = W / 2 + rng.uniform(-W * 0.12, W * 0.12)
            let straw = rng.uniform(0, 1)
            let steps = Int(len)
            let width0 = rng.uniform(2.6, 4.6)
            for s in 0...steps {
                let t = Double(s) / Double(steps)
                let x = x0 + lean * len * 0.45 * t + bend * len * 0.4 * t * t
                let y = H - 1 - len * t * (1 - 0.15 * t * abs(bend))
                let wdt = width0 * (1 - t) + 0.4
                // Green at the base, straw toward the tip.
                let base = (0.16, 0.24, 0.08), tip = mix((0.42, 0.46, 0.18), (0.66, 0.60, 0.34), straw)
                let c = mix(base, tip, pow(t, 0.8))
                let lit = 0.75 + 0.35 * t
                let n = Int(wdt.rounded(.up))
                for k in -n...n {
                    let a = min(1, wdt / 2 + 0.5 - abs(Double(k)))
                    img.blend(Int(x) + k, Int(y), c.0 * lit, c.1 * lit, c.2 * lit, a)
                }
            }
        }
        return img
    }

    /// Bunker sand (tiles): warm, fine grain, faint rake lines.
    static func sand(size n: Int = 512, seed: UInt64 = 17) -> PixelImage {
        var img = PixelImage(width: n, height: n)
        let grain = Noise(seed: seed, period: n)
        let soft = Noise(seed: seed &+ 1, period: 8)
        for y in 0..<n {
            for x in 0..<n {
                let g = grain.hash(x, y)
                let s = soft.fbm(Double(x) / Double(n) * 8, Double(y) / Double(n) * 8, octaves: 3)
                let rake = 0.03 * sin(Double(y) / Double(n) * 2 * Double.pi * 24 + 2 * s)
                let v = 0.9 + 0.12 * (g - 0.5) + 0.10 * (s - 0.5) + rake
                img.set(x, y, 0.90 * v, 0.82 * v, 0.64 * v)
            }
        }
        return img
    }

    /// Large-scale variation over the rough (multiplied on the turf): drier yellow patches,
    /// darker lush ones. Not tiled: it spans the whole ground once.
    static func groundVariation(size n: Int = 1024, seed: UInt64 = 41) -> PixelImage {
        var img = PixelImage(width: n, height: n)
        let big = Noise(seed: seed), mid = Noise(seed: seed &+ 4)
        for y in 0..<n {
            for x in 0..<n {
                let u = Double(x) / Double(n), v = Double(y) / Double(n)
                let a = big.fbm(u * 9, v * 9, octaves: 4)
                let b = mid.fbm(u * 40, v * 40, octaves: 3)
                let dry = smooth(0.45, 0.75, a)
                let lush = smooth(0.55, 0.3, a)
                var c = mix((1.0, 1.0, 1.0), (1.10, 1.03, 0.86), dry)
                c = mix(c, (0.80, 0.90, 0.85), lush * 0.6)
                let speck = 0.92 + 0.16 * b
                img.set(x, y, min(1, c.0 * speck * 0.76), min(1, c.1 * speck * 0.76), min(1, c.2 * speck * 0.72))
            }
        }
        return img
    }
}
