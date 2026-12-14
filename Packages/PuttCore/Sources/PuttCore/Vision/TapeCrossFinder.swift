import Foundation

/// A tape cross found in an image: the intersection of the two strips' center lines.
public struct TapeCross: Equatable, Codable, Sendable {
    /// Pixels, OpenCV convention.
    public var centerPx: Vec2
    /// Direction of each strip (radians, image axes, 0…π).
    public var anglesRad: [Double]
    /// Strip widths in pixels.
    public var widthsPx: [Double]
    /// Edge samples used on each arm: strip 0 −/+, strip 1 −/+.
    public var armSamples: [Int]
    /// RMS distance of the samples from the fitted center lines.
    public var lineRmsPx: Double
}

/// Finds a cross of light tape on a dark mat near a rough guess (a click, or where the cross
/// was last session) and measures its center to a fraction of a pixel. Each strip's center
/// line is fitted from both tape edges along its arms, away from the overlap, so the result
/// doesn't depend on exposure or on how the tape ends were torn.
public enum TapeCrossFinder {
    public struct Config: Sendable {
        /// Half-size of the square searched around the guess.
        public var searchRadiusPx = 160
        /// The tape blob must come within this distance of the guess.
        public var maxGuessDistancePx = 45.0
        public var minBlobPixels = 150
        /// Tape must be at least this much brighter than the mat (luma levels).
        public var minContrast = 25.0
        /// Edge samples needed on every arm.
        public var minSamplesPerArm = 4
        public var maxLineRmsPx = 0.8
        /// Edge samples stop this far before each arm's end (torn tape ends are ragged).
        public var armEndMarginPx = 12.0
        /// Spacing of edge samples along each arm.
        public var sampleStepPx = 1.5

        public init() {}

        /// The crossing of a putting mat's thin printed line with a short printed tick mark:
        /// long line arms, tick arms only a couple of dozen pixels, crisp printed ends.
        public static var printedMat: Config {
            var c = Config()
            c.minBlobPixels = 60
            c.armEndMarginPx = 3
            c.sampleStepPx = 1
            return c
        }
    }

    /// With `lens`, the strips' center lines are fitted after removing lens distortion, so long
    /// strips near the picture's edges (which the lens bends slightly) still fit straight lines.
    public static func find(in img: GrayImage, near guess: Vec2, lens: LensIntrinsics? = nil,
                            config: Config = Config()) -> Result<TapeCross, PuttError> {
        // Fitting space: undistorted normalized coordinates with a lens, else pixels.
        let toFit: (Vec2) -> Vec2? = { p in lens.map { $0.normalized(fromPixel: p) } ?? p }
        let fromFit: (Vec2) -> Vec2 = { q in lens.map { $0.pixel(fromNormalized: q) } ?? q }
        let fitScalePx = lens?.fx ?? 1
        let r = config.searchRadiusPx
        let gx = Int(guess.x.rounded()), gy = Int(guess.y.rounded())
        let x0 = max(0, gx - r), x1 = min(img.width - 1, gx + r)
        let y0 = max(0, gy - r), y1 = min(img.height - 1, gy + r)
        guard x1 - x0 >= 40, y1 - y0 >= 40 else { return .failure(PuttError("Too close to the edge of the picture.")) }
        let ww = x1 - x0 + 1, wh = y1 - y0 + 1

        // 1. Otsu threshold inside the window.
        var hist = [Int](repeating: 0, count: 256)
        for y in y0...y1 { for x in x0...x1 { hist[Int(img.at(x, y))] += 1 } }
        let total = ww * wh
        var sumAll = 0.0
        for i in 0..<256 { sumAll += Double(i * hist[i]) }
        var wB = 0, sumB = 0.0, bestVar = -1.0, thresh = 128
        for t in 0..<256 {
            wB += hist[t]
            if wB == 0 { continue }
            let wF = total - wB
            if wF == 0 { break }
            sumB += Double(t * hist[t])
            let mB = sumB / Double(wB), mF = (sumAll - sumB) / Double(wF)
            let v = Double(wB) * Double(wF) * (mB - mF) * (mB - mF)
            if v > bestVar { bestVar = v; thresh = t }
        }
        var darkSum = 0.0, darkN = 0, lightSum = 0.0, lightN = 0
        for i in 0..<256 {
            if i <= thresh { darkSum += Double(i * hist[i]); darkN += hist[i] } else { lightSum += Double(i * hist[i]); lightN += hist[i] }
        }
        guard darkN > 0, lightN > 0, lightSum / Double(lightN) - darkSum / Double(darkN) >= config.minContrast else {
            return .failure(PuttError("No tape there: nothing bright on the mat near the click."))
        }

        // 2. The bright blob nearest the guess (4-connected).
        var label = [Int32](repeating: 0, count: total)
        var bestBlob: [Int] = [], bestDist = Double.infinity
        var next: Int32 = 0
        var stack: [Int] = []
        for sy in 0..<wh {
            for sx in 0..<ww where label[sy * ww + sx] == 0 && Int(img.at(x0 + sx, y0 + sy)) > thresh {
                next += 1
                var members: [Int] = []
                var dmin = Double.infinity
                stack.append(sy * ww + sx)
                label[sy * ww + sx] = next
                while let k = stack.popLast() {
                    members.append(k)
                    let kx = k % ww, ky = k / ww
                    let dx = Double(x0 + kx) - guess.x, dy = Double(y0 + ky) - guess.y
                    dmin = min(dmin, dx * dx + dy * dy)
                    for (nx, ny) in [(kx - 1, ky), (kx + 1, ky), (kx, ky - 1), (kx, ky + 1)]
                    where nx >= 0 && ny >= 0 && nx < ww && ny < wh && label[ny * ww + nx] == 0
                        && Int(img.at(x0 + nx, y0 + ny)) > thresh {
                        label[ny * ww + nx] = next
                        stack.append(ny * ww + nx)
                    }
                }
                if members.count >= config.minBlobPixels && dmin < bestDist {
                    bestDist = dmin
                    bestBlob = members
                }
            }
        }
        guard !bestBlob.isEmpty, bestDist.squareRoot() <= config.maxGuessDistancePx else {
            return .failure(PuttError("No tape cross near the click. Click right on the middle of the cross."))
        }
        let pts = bestBlob.map { Vec2(Double(x0 + $0 % ww), Double(y0 + $0 / ww)) }
        var c0 = Vec2.zero
        for p in pts { c0 += p }
        c0 = c0 / Double(pts.count)

        // 3. Strip directions: the angle whose perpendicular projection is sharpest is the first
        // strip. Its pixels are then removed and the search repeated for the second, so a
        // strip that looks smaller (seen at an angle) isn't swamped by the bigger one.
        let span = Double(2 * r + 2)
        let bins = Int(span) + 1
        func roughLine(_ theta: Double) -> (offset: Double, width: Double) {
            let nx = -sin(theta), ny = cos(theta)
            var h = [Int](repeating: 0, count: bins)
            for p in pts {
                let b = Int((nx * (p.x - c0.x) + ny * (p.y - c0.y) + span / 2).rounded())
                if b >= 0 && b < bins { h[b] += 1 }
            }
            let peak = h.indices.max { h[$0] < h[$1] }!
            let half = max(1, h[peak] / 2)
            var lo = peak, hi = peak
            while lo > 0 && h[lo - 1] >= half { lo -= 1 }
            while hi < bins - 1 && h[hi + 1] >= half { hi += 1 }
            var sw = 0.0, s = 0.0
            for b in lo...hi { sw += Double(h[b]); s += Double(h[b]) * Double(b) }
            return (s / sw - span / 2, Double(hi - lo + 1))
        }
        func sharpness(_ theta: Double, _ set: [Vec2]) -> Double {
            let nx = -sin(theta), ny = cos(theta)
            var h = [Int](repeating: 0, count: bins)
            for p in set {
                let d = nx * (p.x - c0.x) + ny * (p.y - c0.y) + span / 2
                let b = Int(d / 2) * 2
                if b >= 0 && b < bins { h[b] += 1 }
            }
            var s = 0.0
            for v in h where v > 0 { s += Double(v * v) }
            return s
        }
        let steps = 180
        func bestAngle(_ set: [Vec2], excluding avoid: Int?) -> (Int, Double)? {
            let scores = (0..<steps).map { sharpness(Double($0) * .pi / Double(steps), set) }
            func angDist(_ i: Int, _ j: Int) -> Int { let d = abs(i - j) % steps; return min(d, steps - d) }
            let allowed = scores.indices.filter { i in avoid.map { angDist(i, $0) >= 30 } ?? true }
            guard let i = allowed.max(by: { scores[$0] < scores[$1] }), scores[i] > 0 else { return nil }
            let a = scores[(i + steps - 1) % steps], b = scores[i], c = scores[(i + 1) % steps]
            let den = a - 2 * b + c
            let off = den < 0 ? 0.5 * (a - c) / den : 0
            return (i, (Double(i) + max(-0.5, min(0.5, off))) * .pi / Double(steps))
        }
        guard let (i1, a1) = bestAngle(pts, excluding: nil) else { return .failure(PuttError("Couldn't find the tape strips.")) }
        let first = roughLine(a1)
        let n1 = Vec2(-sin(a1), cos(a1))
        let rest = pts.filter { abs(n1.dot($0 - c0) - first.offset) > first.width / 2 + 2 }
        guard rest.count >= config.minBlobPixels / 3, let (_, a2) = bestAngle(rest, excluding: i1) else {
            return .failure(PuttError("Only one tape strip there: a cross needs two."))
        }
        var angles = [a1, a2]

        // 4. Rough center lines and widths from the blob's projections.
        let rough = angles.map(roughLine)
        var widths = rough.map(\.width)
        // Lines as (point on line, unit direction).
        var lines: [(Vec2, Vec2)] = zip(angles, rough).map { theta, rl in
            let n = Vec2(-sin(theta), cos(theta))
            return (c0 + n * rl.offset, Vec2(cos(theta), sin(theta)))
        }
        guard var center = intersect(lines[0], lines[1]) else { return .failure(PuttError("The tape strips look parallel.")) }

        // 5. Arm lengths: blob extent along each strip.
        func armExtent(_ k: Int, around c: Vec2) -> (neg: Double, pos: Double) {
            let u = lines[k].1, n = Vec2(-u.y, u.x)
            var tmin = 0.0, tmax = 0.0
            for p in pts {
                let v = p - c
                if abs(v.dot(n)) <= widths[k] / 2 {
                    let t = v.dot(u)
                    tmin = min(tmin, t)
                    tmax = max(tmax, t)
                }
            }
            return (-tmin, tmax)
        }

        // 6. Sub-pixel center lines from both edges of each strip, then intersect. Twice.
        var samples = [0, 0, 0, 0], rmsAll = 0.0
        for _ in 0..<2 {
            var newLines: [(Vec2, Vec2)] = []
            var sq = 0.0, count = 0
            for k in 0..<2 {
                let u = lines[k].1, n = Vec2(-u.y, u.x)
                let other = lines[1 - k].1
                let sinA = max(0.3, abs(u.x * other.y - u.y * other.x))
                let cosA = abs(u.dot(other))
                let ext = armExtent(k, around: center)
                let reach = widths[k] / 2 + 8
                // Start far enough out that no part of a profile (±reach across this strip)
                // touches the other strip, which crosses at an angle.
                let clear = (widths[1 - k] / 2 + 2 + cosA * reach) / sinA
                var ts: [Double] = [], ss: [Double] = [], ws: [Double] = []
                var perSide = [0, 0]
                for (side, length) in [(-1.0, ext.neg), (1.0, ext.pos)] {
                    var t = clear
                    while t <= length - config.armEndMarginPx {
                        let base = center + u * (side * t)
                        if let (s, w) = edgeMidpoint(img, base: base, normal: n, reach: reach, expectedWidth: widths[k]) {
                            ts.append(side * t); ss.append(s); ws.append(w)
                            perSide[side < 0 ? 0 : 1] += 1
                        }
                        t += config.sampleStepPx
                    }
                }
                samples[2 * k] = perSide[0]
                samples[2 * k + 1] = perSide[1]
                guard perSide.min()! >= config.minSamplesPerArm else {
                    return .failure(PuttError("That tape isn't a full cross: every strip needs an arm on both sides of the center."))
                }
                // Total least squares line through the edge midpoints, in fitting space. Samples
                // where the strip looks narrower than its neighbours (a slanted arm end, seen at an
                // angle) are dropped, then outliers, then the line is refitted.
                let medW = ws.sorted()[ws.count / 2]
                var fitPts: [Vec2] = []
                for (i, (t, sv)) in zip(ts, ss).enumerated() where ws[i] >= 0.85 * medW {
                    if let q = toFit(center + u * t + n * sv) { fitPts.append(q) }
                }
                func tls(_ pts: [Vec2]) -> (Vec2, Vec2)? {
                    guard pts.count >= 4 else { return nil }
                    var m = Vec2.zero
                    for q in pts { m += q }
                    m = m / Double(pts.count)
                    var sxx = 0.0, sxy = 0.0, syy = 0.0
                    for q in pts { let d = q - m; sxx += d.x * d.x; sxy += d.x * d.y; syy += d.y * d.y }
                    let theta = 0.5 * atan2(2 * sxy, sxx - syy)
                    return (m, Vec2(cos(theta), sin(theta)))
                }
                guard var line = tls(fitPts) else { return .failure(PuttError("Couldn't fit the tape edges.")) }
                for _ in 0..<2 {
                    let nrm = Vec2(-line.1.y, line.1.x)
                    let res = fitPts.map { abs(($0 - line.0).dot(nrm)) * fitScalePx }
                    let mad = res.sorted()[res.count / 2]
                    let keep = zip(fitPts, res).filter { $0.1 <= max(3 * 1.4826 * mad, 0.3) }.map(\.0)
                    guard keep.count >= 2 * config.minSamplesPerArm, let refit = tls(keep) else { break }
                    fitPts = keep
                    line = refit
                }
                let normFit = Vec2(-line.1.y, line.1.x)
                for q in fitPts { let e = (q - line.0).dot(normFit) * fitScalePx; sq += e * e; count += 1 }
                newLines.append(line)
                widths[k] = ws.sorted()[ws.count / 2]
            }
            guard let cFit = intersect(newLines[0], newLines[1]) else { return .failure(PuttError("The tape strips look parallel.")) }
            center = fromFit(cFit)
            // Back to pixel-space lines through the new center for the next pass.
            let step = lens.map { 20 / $0.fx } ?? 1
            lines = newLines.map { l in
                let ahead = fromFit(cFit + l.1 * step)
                return (center, (ahead - center).normalized)
            }
            rmsAll = (sq / Double(max(count, 1))).squareRoot()
        }
        angles = lines.map { l in
            var a = atan2(l.1.y, l.1.x)
            if a < 0 { a += .pi }
            if a >= .pi { a -= .pi }
            return a
        }
        guard rmsAll <= config.maxLineRmsPx else {
            return .failure(PuttError(String(format: "Tape edges too ragged (%.1f px). Use straight, flat strips.", rmsAll)))
        }
        guard (center - c0).length < Double(r) else { return .failure(PuttError("Couldn't locate the crossing point.")) }
        return .success(TapeCross(centerPx: center, anglesRad: angles, widthsPx: widths, armSamples: samples, lineRmsPx: rmsAll))
    }

    /// Where a profile across the strip crosses half-way between mat and tape on each side;
    /// returns the midpoint's offset along `normal` and the width.
    private static func edgeMidpoint(_ img: GrayImage, base: Vec2, normal n: Vec2, reach: Double,
                                     expectedWidth: Double) -> (Double, Double)? {
        let step = 0.5
        let count = Int(reach / step)
        var prof: [Double] = []
        prof.reserveCapacity(2 * count + 1)
        for i in -count...count {
            let p = base + n * (Double(i) * step)
            guard let v = img.sample(p.x, p.y) else { return nil }
            prof.append(v)
        }
        let mid = count
        let lo = (prof[0] + prof[1] + prof[2] + prof[prof.count - 1] + prof[prof.count - 2] + prof[prof.count - 3]) / 6
        let core = Int(expectedWidth / 4 / step)
        var central = Array(prof[max(0, mid - core)...min(prof.count - 1, mid + core)])
        central.sort()
        let hi = central[central.count / 2]
        guard hi - lo >= 20 else { return nil }
        let level = (hi + lo) / 2
        guard prof[mid] > level else { return nil }
        var i = mid
        while i > 0 && prof[i - 1] > level { i -= 1 }
        guard i > 0 else { return nil }
        let left = Double(i - 1 - mid) * step + step * (level - prof[i - 1]) / (prof[i] - prof[i - 1])
        var j = mid
        while j < prof.count - 1 && prof[j + 1] > level { j += 1 }
        guard j < prof.count - 1 else { return nil }
        let right = Double(j - mid) * step + step * (prof[j] - level) / (prof[j] - prof[j + 1])
        let w = right - left
        guard w > 0.6 * expectedWidth, w < 1.5 * expectedWidth + 2 else { return nil }
        return ((left + right) / 2, w)
    }

    private static func intersect(_ l1: (Vec2, Vec2), _ l2: (Vec2, Vec2)) -> Vec2? {
        let (p, u) = l1, (q, v) = l2
        let den = u.x * v.y - u.y * v.x
        guard abs(den) > 1e-6 else { return nil }
        let w = q - p
        let t = (w.x * v.y - w.y * v.x) / den
        return p + u * t
    }
}
