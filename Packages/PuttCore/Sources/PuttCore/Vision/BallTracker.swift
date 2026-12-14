import Foundation

/// A rectangle of camera pixels.
public struct PixelBox: Codable, Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Finds the ball on the mat, waits for it to sit still, then follows it after impact and
/// fits the launch (TRACKING.md sections 5–7). Works on the luma of the tracking zone only
/// (`roi`), one frame at a time, on whatever queue calls it (never the main thread).
///
/// The golfer puts a ball down; after it has been still for `stillSeconds` the tracker is
/// ready. When it moves off the spot, the tracker follows it until it leaves the picture,
/// stops or is lost, then reports the shot and looks for the next ball.
public final class BallTracker {
    public struct Config: Sendable {
        /// Frames averaged for the empty-mat background.
        public var learnFrames = 10
        /// Ball pixels must be this much brighter than the background (luma levels).
        public var diffThreshold: Float = 28
        public var stillSeconds = 0.4
        /// Frame-to-frame wobble allowed for a ball at rest, pixels.
        public var stillTolerancePx = 2.5
        /// The ball has launched once it's this fraction of its radius off the spot.
        public var launchFraction = 0.4
        public var maxTrackSeconds = 1.0
        /// Frames in a row without the ball that end tracking.
        public var lostFrames = 3
        /// A ready ball missing this long was picked up.
        public var lostBallSeconds = 1.5
        /// Fastest putt followed, m/s.
        public var maxSpeedMps = 5.0
        /// Tracking zone around the reference marks on the mat, meters.
        public var zoneBehindM = 0.5
        public var zoneAheadM = 0.35
        public var zoneSideM = 0.09

        public init() {}
    }

    public enum State: String, Sendable {
        /// Learning the empty mat.
        case learning
        /// No ball at rest yet.
        case searching
        /// A ball sits still on its spot: putt.
        case ready
        /// Following a putt.
        case tracking
    }

    public enum Event: Sendable {
        case ready(BallObservation)
        /// The ready ball disappeared without a putt (picked up).
        case lost
        case shot(ShotReport)
        /// The background was relearned (big lighting change).
        case relearned
    }

    public let config: Config
    public let mat: MatCalibration
    public let lens: LensIntrinsics
    /// The part of the picture tracked. Callers pass exactly these pixels.
    public let roi: PixelBox
    /// Ball radius in pixels near the middle of the zone.
    public let ballRadiusPx: Double
    /// Pixels per meter on the mat near the middle of the zone.
    public let pxPerM: Double

    public private(set) var state: State = .learning
    /// Latest ball seen (for drawing).
    public private(set) var lastBall: BallObservation?
    public private(set) var address: BallObservation?
    public private(set) var track: [BallObservation] = []
    /// Diagnostics (tests and shot debugging).
    public var debugLog: ((String) -> Void)?

    // Background, full ROI resolution.
    private var bg: [Float]
    private var learnSum: [Float]
    private var learned = 0
    private var matLevel: Float = 30
    private var lineLevel: Float = 255
    private var frameNo = 0
    private var massiveSince: Double?

    // Searching.
    private var stillSamples: [(t: Double, px: Vec2, area: Double)] = []
    // Ready.
    private var lastSeenAtAddress = 0.0
    private var pendingLaunch: BallObservation?
    // Tracking.
    private var lostCount = 0
    private var trackStart = 0.0
    private var lastTime = 0.0

    public init?(mat: MatCalibration, lens: LensIntrinsics, config: Config = Config()) {
        self.config = config
        self.mat = mat
        self.lens = lens
        // Zone: the reference marks' bounding box on the mat, widened.
        let xs = mat.crossesM.map(\.x), ys = mat.crossesM.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        var us: [Double] = [], vs: [Double] = []
        let zx0 = x0 - config.zoneBehindM, zxSpan = x1 - x0 + config.zoneBehindM + config.zoneAheadM
        let zy0 = y0 - config.zoneSideM, zySpan = y1 - y0 + 2 * config.zoneSideM
        var corners: [Vec2] = []
        for i in 0...8 {
            for j in 0...4 {
                let fx: Double = Double(i) / 8, fy: Double = Double(j) / 4
                corners.append(Vec2(zx0 + zxSpan * fx, zy0 + zySpan * fy))
            }
        }
        for c in corners {
            for z in [0.0, 2 * Ball.radiusM] {
                guard let nrm = mat.pose.project(Vector3(c.x, c.y, z)) else { continue }
                let p = lens.pixel(fromNormalized: nrm)
                us.append(p.x)
                vs.append(p.y)
            }
        }
        guard let umin = us.min(), let umax = us.max(), let vmin = vs.min(), let vmax = vs.max() else { return nil }
        let bx0 = max(0, Int(umin.rounded(.down))) & ~1, by0 = max(0, Int(vmin.rounded(.down))) & ~1
        let bx1 = min(lens.width, Int(umax.rounded(.up))), by1 = min(lens.height, Int(vmax.rounded(.up)))
        let w = (bx1 - bx0) & ~1, h = (by1 - by0) & ~1
        guard w >= 64, h >= 64 else { return nil }
        roi = PixelBox(x: bx0, y: by0, width: w, height: h)
        // Ball size from the pose at the middle of the zone.
        let mid = Vec2((x0 + x1) / 2, (y0 + y1) / 2)
        guard let c0 = mat.pose.project(Vector3(mid.x, mid.y, Ball.radiusM)),
              let c1 = mat.pose.project(Vector3(mid.x + 0.1, mid.y, Ball.radiusM)) else { return nil }
        let p0 = lens.pixel(fromNormalized: c0), p1 = lens.pixel(fromNormalized: c1)
        pxPerM = (p1 - p0).length / 0.1
        ballRadiusPx = pxPerM * Ball.radiusM
        bg = [Float](repeating: 0, count: w * h)
        learnSum = [Float](repeating: 0, count: w * h)
    }

    public var expectedAreaPx: Double { .pi * ballRadiusPx * ballRadiusPx }

    /// Starts over: relearns the empty mat.
    public func reset() {
        state = .learning
        learned = 0
        for i in learnSum.indices { learnSum[i] = 0 }
        stillSamples = []
        address = nil
        track = []
        pendingLaunch = nil
        lastBall = nil
    }

    /// One frame: `pixels` is the ROI's luma, `roi.width × roi.height`, row-major.
    public func process(pixels: [UInt8], timestampSec t: Double) -> [Event] {
        precondition(pixels.count >= roi.width * roi.height, "pass the ROI's pixels")
        frameNo += 1
        if state == .learning { return learn(pixels) }
        let blobs = findBlobs(pixels)
        if let log = debugLog {
            log(String(format: "t=%.3f %@ ", t, state.rawValue) + blobs.map {
                String(format: "[(%.1f,%.1f) a=%.0f/%.0f maj=%.1f min=%.1f r=%.1f still=%d move=%d]", $0.center.x, $0.center.y, $0.area,
                       expectedAreaPx, $0.sigmaMajor, $0.sigmaMinor, ballRadiusPx, isRound($0, moving: false) ? 1 : 0,
                       isRound($0, moving: true) ? 1 : 0)
            }.joined(separator: " "))
        }
        var events: [Event] = []

        // A big change everywhere (lights, auto exposure): relearn rather than track garbage.
        let fgArea = blobs.reduce(0) { $0 + $1.area }
        if fgArea > 0.25 * Double(roi.width * roi.height) {
            if massiveSince == nil { massiveSince = t }
            if let s = massiveSince, t - s > 1.0, state != .tracking {
                reset()
                massiveSince = nil
                return [.relearned]
            }
        } else {
            massiveSince = nil
        }

        switch state {
        case .learning:
            break
        case .searching:
            if let e = search(blobs, pixels, t) { events.append(e) }
        case .ready:
            events += ready(blobs, pixels, t)
        case .tracking:
            if let e = follow(blobs, pixels, t) { events.append(e) }
        }
        if state != .tracking && frameNo % 4 == 0 { updateBackground(pixels) }
        lastTime = t
        return events
    }

    // MARK: Background

    private func learn(_ pixels: [UInt8]) -> [Event] {
        let n = roi.width * roi.height
        learnSum.withUnsafeMutableBufferPointer { s in
            pixels.withUnsafeBufferPointer { p in
                for i in 0..<n { s[i] += Float(p[i]) }
            }
        }
        learned += 1
        guard learned >= config.learnFrames else { return [] }
        let k = Float(learned)
        for i in 0..<n { bg[i] = learnSum[i] / k }
        // Mat level: median of a sample.
        var sample: [Float] = []
        for i in stride(from: 0, to: n, by: 97) { sample.append(bg[i]) }
        sample.sort()
        matLevel = sample[sample.count / 2]
        lineLevel = matLevel + 60
        // A ball already lying there would become part of the background: paint it out.
        inpaintBalls()
        state = .searching
        return []
    }

    /// Ball-sized round bright blobs in the background are replaced with the mat level.
    private func inpaintBalls() {
        let w = roi.width, h = roi.height
        var mask = [Bool](repeating: false, count: w * h)
        let thr = matLevel + config.diffThreshold
        for i in 0..<(w * h) where bg[i] > thr { mask[i] = true }
        for b in components(mask, w, h, step: 1) where isRound(b, moving: false) {
            let r = ballRadiusPx * 1.35
            let cx = b.center.x - Double(roi.x), cy = b.center.y - Double(roi.y)
            for y in max(0, Int(cy - r))...min(h - 1, Int(cy + r)) {
                for x in max(0, Int(cx - r))...min(w - 1, Int(cx + r)) {
                    let dx = Double(x) - cx, dy = Double(y) - cy
                    if dx * dx + dy * dy <= r * r { bg[y * w + x] = matLevel }
                }
            }
        }
    }

    private func updateBackground(_ pixels: [UInt8]) {
        let w = roi.width, h = roi.height
        // Keep the ball (and anything near it) out of the background.
        var keepOut: [Vec2] = []
        if let a = address { keepOut.append(a.px - Vec2(Double(roi.x), Double(roi.y))) }
        if let l = lastBall { keepOut.append(l.px - Vec2(Double(roi.x), Double(roi.y))) }
        for s in stillSamples.suffix(1) { keepOut.append(s.px - Vec2(Double(roi.x), Double(roi.y))) }
        let r2 = (2 * ballRadiusPx) * (2 * ballRadiusPx)
        let big = 2 * config.diffThreshold
        bg.withUnsafeMutableBufferPointer { b in
            pixels.withUnsafeBufferPointer { p in
                for y in 0..<h {
                    for x in 0..<w {
                        let i = y * w + x
                        let d = Float(p[i]) - b[i]
                        guard abs(d) < big else { continue }
                        var near = false
                        for k in keepOut {
                            let dx = Double(x) - k.x, dy = Double(y) - k.y
                            if dx * dx + dy * dy < r2 { near = true; break }
                        }
                        if !near { b[i] += 0.05 * d }
                    }
                }
            }
        }
    }

    // MARK: Blobs

    struct Blob {
        /// Full-picture pixels.
        var center: Vec2
        var area: Double
        /// Standard deviations along the major and minor axes, pixels.
        var sigmaMajor: Double
        var sigmaMinor: Double
        /// Major axis direction.
        var axis: Vec2
        /// ROI pixel bounds.
        var minX: Int, minY: Int, maxX: Int, maxY: Int
    }

    /// Bright foreground at half resolution (2×2 blocks), then connected components.
    private func findBlobs(_ pixels: [UInt8]) -> [Blob] {
        let w = roi.width, h = roi.height, dw = w / 2, dh = h / 2
        var mask = [Bool](repeating: false, count: dw * dh)
        let thr4 = 4 * config.diffThreshold
        bg.withUnsafeBufferPointer { b in
            pixels.withUnsafeBufferPointer { p in
                for j in 0..<dh {
                    let r0 = 2 * j * w, r1 = r0 + w
                    for i in 0..<dw {
                        let x = 2 * i
                        let s = Float(p[r0 + x]) + Float(p[r0 + x + 1]) + Float(p[r1 + x]) + Float(p[r1 + x + 1])
                        let sb = b[r0 + x] + b[r0 + x + 1] + b[r1 + x] + b[r1 + x + 1]
                        if s - sb > thr4 { mask[j * dw + i] = true }
                    }
                }
            }
        }
        let minArea = 0.15 * expectedAreaPx
        return components(mask, dw, dh, step: 2).filter { $0.area >= minArea }
    }

    /// Connected components (4-neighbour) of a mask at `step` pixels per mask pixel.
    private func components(_ mask: [Bool], _ w: Int, _ h: Int, step: Int) -> [Blob] {
        var seen = [Bool](repeating: false, count: w * h)
        var out: [Blob] = []
        var stack: [Int] = []
        let s = Double(step)
        for start in 0..<(w * h) where mask[start] && !seen[start] {
            seen[start] = true
            stack.append(start)
            var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0
            var minX = Int.max, minY = Int.max, maxX = 0, maxY = 0
            while let k = stack.popLast() {
                let x = k % w, y = k / w
                let fx = Double(x), fy = Double(y)
                n += 1; sx += fx; sy += fy; sxx += fx * fx; syy += fy * fy; sxy += fx * fy
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                if x > 0, mask[k - 1], !seen[k - 1] { seen[k - 1] = true; stack.append(k - 1) }
                if x < w - 1, mask[k + 1], !seen[k + 1] { seen[k + 1] = true; stack.append(k + 1) }
                if y > 0, mask[k - w], !seen[k - w] { seen[k - w] = true; stack.append(k - w) }
                if y < h - 1, mask[k + w], !seen[k + w] { seen[k + w] = true; stack.append(k + w) }
            }
            let mx = sx / n, my = sy / n
            // Covariance in full pixels (a block of `step` adds step²/12 per axis).
            let cxx = (sxx / n - mx * mx) * s * s + s * s / 12
            let cyy = (syy / n - my * my) * s * s + s * s / 12
            let cxy = (sxy / n - mx * my) * s * s
            let tr = cxx + cyy, det = cxx * cyy - cxy * cxy
            let disc = max(0, tr * tr / 4 - det).squareRoot()
            let l1 = tr / 2 + disc, l2 = max(0, tr / 2 - disc)
            let th = 0.5 * atan2(2 * cxy, cxx - cyy)
            let center = Vec2(mx * s + (s - 1) / 2 + Double(roi.x), my * s + (s - 1) / 2 + Double(roi.y))
            out.append(Blob(center: center, area: n * s * s, sigmaMajor: l1.squareRoot(), sigmaMinor: l2.squareRoot(),
                            axis: Vec2(cos(th), sin(th)),
                            minX: minX * step, minY: minY * step, maxX: maxX * step + step - 1, maxY: maxY * step + step - 1))
        }
        return out
    }

    /// A ball at rest: about the right size and round. Moving: blurred into a streak whose
    /// width is still the ball's (a putter head is wider across and doesn't pass).
    private func isRound(_ b: Blob, moving: Bool) -> Bool {
        let a0 = expectedAreaPx, r = ballRadiusPx
        if moving {
            return b.area >= 0.35 * a0 && b.area <= 7 * a0 && b.sigmaMinor >= 0.28 * r && b.sigmaMinor <= 0.72 * r
        }
        return b.area >= 0.5 * a0 && b.area <= 1.6 * a0 && b.sigmaMajor <= 1.35 * b.sigmaMinor
            && b.sigmaMinor >= 0.33 * r && b.sigmaMinor <= 0.66 * r
    }

    /// Sub-pixel center: brightness-weighted centroid over the blob at full resolution. Where
    /// the ball covers a printed white line it can't be told from the line, so line pixels
    /// inside the ball's outline count as ball.
    private func refine(_ b: Blob, _ pixels: [UInt8], moving: Bool) -> Vec2 {
        let w = roi.width, h = roi.height
        let pad = 4
        let x0 = max(0, b.minX - pad), x1 = min(w - 1, b.maxX + pad)
        let y0 = max(0, b.minY - pad), y1 = min(h - 1, b.maxY + pad)
        var peak: Float = 0
        for y in y0...y1 { for x in x0...x1 { peak = max(peak, Float(pixels[y * w + x]) - bg[y * w + x]) } }
        let lo = config.diffThreshold / 2, span = max(peak * 0.75 - lo, 10)
        var c = b.center - Vec2(Double(roi.x), Double(roi.y))
        let r = ballRadiusPx
        let halfLen = moving ? max(0, 3.0.squareRoot() * b.sigmaMajor - r) : 0
        for _ in 0..<2 {
            var sw = 0.0, sx = 0.0, sy = 0.0
            for y in y0...y1 {
                for x in x0...x1 {
                    let i = y * w + x
                    var wt: Double
                    if bg[i] > lineLevel {
                        // Printed line: ball if inside the outline (a disk, or a capsule when blurred).
                        let d = Vec2(Double(x), Double(y)) - c
                        let along = d.dot(b.axis), across = abs(d.x * b.axis.y - d.y * b.axis.x)
                        let a = max(0, abs(along) - halfLen)
                        wt = a * a + across * across <= (r - 0.5) * (r - 0.5) ? 1 : 0
                    } else {
                        wt = Double(min(1, max(0, (Float(pixels[i]) - bg[i] - lo) / span)))
                    }
                    if wt > 0 { sw += wt; sx += wt * Double(x); sy += wt * Double(y) }
                }
            }
            guard sw > 0 else { break }
            c = Vec2(sx / sw, sy / sw)
        }
        return c + Vec2(Double(roi.x), Double(roi.y))
    }

    private func observe(_ b: Blob, _ pixels: [UInt8], _ t: Double, moving: Bool) -> BallObservation? {
        let px = refine(b, pixels, moving: moving)
        guard let m = mat.matPoint(fromPixel: px, lens: lens, heightM: Ball.radiusM) else { return nil }
        return BallObservation(timestampSec: t, px: px, mat: m, areaPx: b.area)
    }

    // MARK: States

    private func search(_ blobs: [Blob], _ pixels: [UInt8], _ t: Double) -> Event? {
        let round = blobs.filter { isRound($0, moving: false) }
        guard !round.isEmpty else { stillSamples = []; return nil }
        let pick: Blob
        if let last = stillSamples.last, let near = round.min(by: { ($0.center - last.px).length < ($1.center - last.px).length }),
           (near.center - last.px).length <= 3 * config.stillTolerancePx {
            pick = near
        } else {
            pick = round.min { abs($0.area - expectedAreaPx) < abs($1.area - expectedAreaPx) }!
        }
        let px = refine(pick, pixels, moving: false)
        if let first = stillSamples.first, (px - first.px).length > config.stillTolerancePx {
            stillSamples = []
        }
        stillSamples.append((t, px, pick.area))
        lastBall = observe(pick, pixels, t, moving: false)
        guard let first = stillSamples.first, t - first.t >= config.stillSeconds else { return nil }
        // At rest: the address is the average of the still frames.
        var mean = Vec2.zero
        for s in stillSamples { mean += s.px }
        mean = mean / Double(stillSamples.count)
        guard let m = mat.matPoint(fromPixel: mean, lens: lens, heightM: Ball.radiusM) else { return nil }
        let obs = BallObservation(timestampSec: t, px: mean, mat: m, areaPx: pick.area)
        address = obs
        lastSeenAtAddress = t
        pendingLaunch = nil
        stillSamples = []
        state = .ready
        return .ready(obs)
    }

    private func ready(_ blobs: [Blob], _ pixels: [UInt8], _ t: Double) -> [Event] {
        guard let addr = address else { state = .searching; return [] }
        let launchPx = max(3, config.launchFraction * ballRadiusPx)
        let dt = max(t - lastTime, 1.0 / 240)
        let reach = config.maxSpeedMps * dt * pxPerM + 2 * ballRadiusPx
        // Still at the address?
        if let still = blobs.first(where: { ($0.center - addr.px).length <= launchPx && isRound($0, moving: false) }) {
            lastSeenAtAddress = t
            pendingLaunch = nil
            lastBall = observe(still, pixels, t, moving: false)
            return []
        }
        // Moved: a ball-shaped blob off the spot. Confirmed by a second sighting further out.
        let candidates = blobs.filter { isRound($0, moving: true) }
            .compactMap { b -> (Blob, Double)? in
                let d = (b.center - addr.px).length
                return d > launchPx && d <= reach + (pendingLaunch.map { ($0.px - addr.px).length } ?? 0) ? (b, d) : nil
            }
        if let pending = pendingLaunch {
            let dPend = (pending.px - addr.px).length
            if let next = candidates.filter({ $0.1 > dPend + 1 }).min(by: { $0.1 < $1.1 }),
               let obs = observe(next.0, pixels, t, moving: true) {
                state = .tracking
                track = [pending, obs]
                trackStart = pending.timestampSec
                lostCount = 0
                pendingLaunch = nil
                lastBall = obs
                return []
            }
            if t - pending.timestampSec > 3 * dt { pendingLaunch = nil }
        } else if let first = candidates.min(by: { $0.1 < $1.1 }), first.1 <= reach,
                  let obs = observe(first.0, pixels, t, moving: true) {
            pendingLaunch = obs
            lastBall = obs
            return []
        }
        if t - lastSeenAtAddress > config.lostBallSeconds {
            address = nil
            pendingLaunch = nil
            state = .searching
            return [.lost]
        }
        return []
    }

    private func follow(_ blobs: [Blob], _ pixels: [UInt8], _ t: Double) -> Event? {
        guard let last = track.last else { state = .searching; return nil }
        let dt = t - last.timestampSec
        var v = Vec2.zero
        if track.count >= 2 {
            let prev = track[track.count - 2]
            let ddt = last.timestampSec - prev.timestampSec
            if ddt > 0 { v = (last.px - prev.px) / ddt }
        }
        let predicted = last.px + v * dt
        let gate = max(3 * ballRadiusPx, 0.5 * v.length * dt + 2 * ballRadiusPx)
        let near = blobs.filter { isRound($0, moving: true) && ($0.center - predicted).length <= gate }
            .min { ($0.center - predicted).length < ($1.center - predicted).length }
        if let b = near, let obs = observe(b, pixels, t, moving: true) {
            track.append(obs)
            lastBall = obs
            lostCount = 0
        } else {
            lostCount += 1
        }
        let stopped: Bool = {
            guard track.count >= 6 else { return false }
            let tail = track.suffix(4)
            return (tail.last!.px - tail.first!.px).length < 2
        }()
        let done = lostCount >= config.lostFrames || t - trackStart > config.maxTrackSeconds || stopped || track.count >= 60
        guard done else { return nil }
        var pts = track
        if stopped { pts.removeLast(3) }
        var report = ShotReport(address: address, points: pts, measurement: nil, rejection: nil)
        switch ShotFit.fit(points: pts, address: address?.mat) {
        case .success(let m): report.measurement = m
        case .failure(let e): report.rejection = e.description
        }
        state = .searching
        address = nil
        track = []
        stillSamples = []
        return .shot(report)
    }
}
