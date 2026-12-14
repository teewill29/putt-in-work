import Foundation

/// A pixel rectangle in full-sensor coordinates.
public struct PixelRect: Equatable, Codable, Sendable {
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

/// One 8-bit luma frame, possibly a crop of the sensor. Pixel (i, j) of `pixels` is sensor
/// pixel (originX + i, originY + j).
public struct LumaFrame: Sendable {
    public var index: Int
    /// Start of exposure of sensor row 0, seconds.
    public var timestampSec: Double
    public var originX: Int
    public var originY: Int
    public var width: Int
    public var height: Int
    public var pixels: [UInt8]

    /// Local (crop) coordinates.
    public subscript(x: Int, y: Int) -> UInt8 { pixels[y * width + x] }
}

/// A printed line on the mat, running along x (a putting mat's alignment line).
public struct FixtureMatLine: Equatable, Codable, Sendable {
    public var y: Double
    public var widthM: Double
    public var luma: Double

    public init(y: Double, widthM: Double, luma: Double) {
        self.y = y
        self.widthM = widthM
        self.luma = luma
    }
}

/// Everything needed to render a synthetic putt clip.
public struct FixtureSpec: Codable, Sendable {
    public var name: String
    public var camera: FixtureCamera
    public var ball: BallMotion
    public var putter: PutterMotion?
    /// Nominal frame rate (e.g. 59.94).
    public var fps: Double
    public var frameCount: Int
    public var startTimeSec: Double
    public var exposureSec: Double
    /// Gaussian jitter added to each frame timestamp (sigma, seconds). Real clips have ~0.
    public var timestampJitterSec: Double = 0
    /// Frame indices that are dropped (never delivered).
    public var droppedFrames: [Int] = []
    /// Sensor noise sigma, luma levels.
    public var noiseSigma: Double = 2
    public var carpetLuma: Double = 60
    /// Carpet texture amplitude, luma levels.
    public var carpetTextureAmp: Double = 10
    public var ballLuma: Double = 235
    /// 0…1, how dark the contact shadow is at its center.
    public var shadowStrength: Double = 0.45
    /// Spatial supersamples per pixel axis (2 → 4 samples per pixel).
    public var spatialSamples: Int = 2
    /// Time samples per exposure (motion blur). 0 → pick from motion.
    public var temporalSamples: Int = 0
    public var seed: UInt64 = 1
    /// Render only this part of the sensor (the tracking zone). nil = full frame.
    public var crop: PixelRect?
    /// Printed lines on the mat.
    public var matLines: [FixtureMatLine]?

    public init(name: String, camera: FixtureCamera, ball: BallMotion, putter: PutterMotion?, fps: Double,
                frameCount: Int, startTimeSec: Double, exposureSec: Double) {
        self.name = name
        self.camera = camera
        self.ball = ball
        self.putter = putter
        self.fps = fps
        self.frameCount = frameCount
        self.startTimeSec = startTimeSec
        self.exposureSec = exposureSec
    }
}

/// True values that ship with a fixture.
public struct FixtureTruth: Codable, Sendable {
    public struct FrameTruth: Codable, Sendable {
        public var index: Int
        /// Start of exposure of row 0.
        public var timestampSec: Double
        /// Ball center on the mat (x, y) at `timestampSec`.
        public var ballX: Double
        public var ballY: Double
    }

    public var spec: FixtureSpec
    public var launchSpeedMps: Double
    /// CCW from the target line (positive = left).
    public var directionRad: Double
    /// Golfer convention: positive = right of target.
    public var startDirectionRightRad: Double
    public var impactTimeSec: Double
    public var decelMps2: Double
    public var frames: [FrameTruth]
    public var notes = "Mat frame: origin = address, x toward target, y left, z up. Pixel (0,0) center is at u=0,v=0 (OpenCV). Timestamps = start of exposure at the top edge of the sensor; sensor coordinate v starts exposing ((v + 0.5) / height) * readoutSec later."
}

public struct FixtureRenderer: Sendable {
    public let spec: FixtureSpec
    /// The rendered area in sensor pixels.
    public let area: PixelRect
    private let background: [Float]
    private let noiseTable: [Float]

    public init(spec: FixtureSpec) {
        self.spec = spec
        let full = PixelRect(x: 0, y: 0, width: spec.camera.width, height: spec.camera.height)
        let a = spec.crop ?? full
        precondition(a.x >= 0 && a.y >= 0 && a.width > 0 && a.height > 0
                     && a.x + a.width <= full.width && a.y + a.height <= full.height, "crop outside sensor")
        area = a
        var bg = [Float](repeating: 0, count: a.width * a.height)
        let amp = spec.carpetTextureAmp
        for j in 0..<a.height {
            for i in 0..<a.width {
                // Coarse fibers + fine grain, fixed per sensor pixel (it's static carpet).
                let x = a.x + i, y = a.y + j
                let coarse = valueNoise(Double(x), Double(y), scale: 6, seed: spec.seed &+ 11) - 0.5
                let fine = latticeHash(x, y, spec.seed &+ 23) - 0.5
                bg[j * a.width + i] = Float(spec.carpetLuma + amp * (1.2 * coarse + 0.8 * fine))
            }
        }
        if let lines = spec.matLines, !lines.isEmpty {
            // Area-weighted coverage of each line across the pixel's footprint on the mat.
            let cam = spec.camera
            for j in 0..<a.height {
                for i in 0..<a.width {
                    let dir = cam.ray(u: Double(a.x + i), v: Double(a.y + j))
                    guard dir.z < -1e-9 else { continue }
                    let tg = -cam.position.z / dir.z
                    let gy = cam.position.y + dir.y * tg
                    let footprint = tg / cam.fx
                    var v = Double(bg[j * a.width + i])
                    for l in lines {
                        let cover = max(0, min(1, (l.widthM / 2 - abs(gy - l.y)) / footprint + 0.5))
                        if cover > 0 { v += (l.luma - v) * cover }
                    }
                    bg[j * a.width + i] = Float(v)
                }
            }
        }
        background = bg
        var rng = FixtureRNG(seed: spec.seed &+ 977)
        noiseTable = (0..<65536).map { _ in Float(rng.gaussian()) }
    }

    /// Nominal timestamps (with jitter) for every frame index, dropped or not.
    public func timestamps() -> [Double] {
        var rng = FixtureRNG(seed: spec.seed &+ 101)
        return (0..<spec.frameCount).map { i in
            spec.startTimeSec + Double(i) / spec.fps + (spec.timestampJitterSec > 0 ? rng.gaussian() * spec.timestampJitterSec : 0)
        }
    }

    public func truth() -> FixtureTruth {
        let ts = timestamps()
        let dropped = Set(spec.droppedFrames)
        let frames = (0..<spec.frameCount).filter { !dropped.contains($0) }.map { i -> FixtureTruth.FrameTruth in
            let c = spec.ball.center(at: ts[i])
            return .init(index: i, timestampSec: ts[i], ballX: c.x, ballY: c.y)
        }
        return FixtureTruth(spec: spec, launchSpeedMps: spec.ball.launchSpeedMps, directionRad: spec.ball.directionRad,
                            startDirectionRightRad: -spec.ball.directionRad, impactTimeSec: spec.ball.impactTimeSec,
                            decelMps2: spec.ball.decelMps2, frames: frames)
    }

    /// Renders every delivered (non-dropped) frame.
    public func renderAll() -> [LumaFrame] {
        let ts = timestamps()
        let dropped = Set(spec.droppedFrames)
        return (0..<spec.frameCount).filter { !dropped.contains($0) }.map { render(index: $0, timestampSec: ts[$0]) }
    }

    public func render(index: Int, timestampSec t0: Double) -> LumaFrame {
        let cam = spec.camera
        let w = area.width
        let h = cam.height
        var img = background

        // Time window this frame sees: first row starts at t0, last row ends at t0 + readout + exposure.
        let tEnd = t0 + cam.readoutSec + spec.exposureSec
        let r = FixtureConstants.ballRadiusM
        var boxes: [(Int, Int, Int, Int)] = []

        // Ball (with shadow margin).
        let b0 = spec.ball.center(at: t0), b1 = spec.ball.center(at: tEnd)
        if let box = pixelBox(minX: min(b0.x, b1.x) - 1.6 * r, maxX: max(b0.x, b1.x) + 1.6 * r,
                              minY: min(b0.y, b1.y) - 1.6 * r, maxY: max(b0.y, b1.y) + 1.6 * r,
                              minZ: 0, maxZ: 2 * r) {
            boxes.append(box)
        }
        if let p = spec.putter {
            let f0 = p.faceX(at: t0), f1 = p.faceX(at: tEnd)
            if let box = pixelBox(minX: min(f0, f1) - p.depthM, maxX: max(f0, f1),
                                  minY: p.centerY - p.lengthM / 2, maxY: p.centerY + p.lengthM / 2,
                                  minZ: p.topHeightM, maxZ: p.topHeightM) {
                boxes.append(box)
            }
        }

        // Motion in pixels during one row's exposure decides how many time samples we need.
        let ballSpeedPx = spec.ball.launchSpeedMps * cam.fx / max(cam.position.z - r, 0.1)
        let putterSpeedPx = (spec.putter?.impactSpeedMps ?? 0) * cam.fx / max(cam.position.z, 0.1)
        let blurPx = max(ballSpeedPx, putterSpeedPx) * spec.exposureSec
        let nt = spec.temporalSamples > 0 ? spec.temporalSamples : min(64, max(1, Int((blurPx * 2).rounded(.up))))
        let ns = max(1, spec.spatialSamples)

        var covered = [Bool](repeating: false, count: area.width * area.height)
        for (x0, y0, x1, y1) in boxes {
            for py in y0...y1 {
                for px in x0...x1 {
                    let idx = (py - area.y) * w + (px - area.x)
                    if covered[idx] { continue }
                    covered[idx] = true
                    var sum = 0.0
                    for sy in 0..<ns {
                        let v = Double(py) + (Double(sy) + 0.5) / Double(ns) - 0.5
                        let rowStart = t0 + (v + 0.5) / Double(h) * cam.readoutSec
                        for sx in 0..<ns {
                            let u = Double(px) + (Double(sx) + 0.5) / Double(ns) - 0.5
                            let dir = cam.ray(u: u, v: v)
                            for k in 0..<nt {
                                let t = rowStart + (Double(k) + 0.5) / Double(nt) * spec.exposureSec
                                sum += shade(dir: dir, t: t, groundLuma: Double(background[idx]))
                            }
                        }
                    }
                    img[idx] = Float(sum / Double(ns * ns * nt))
                }
            }
        }

        // Sensor noise and quantization.
        var rng = FixtureRNG(seed: spec.seed &+ UInt64(index) &* 7919 &+ 3)
        let n = area.width * area.height
        var out = [UInt8](repeating: 0, count: n)
        let sigma = Float(spec.noiseSigma)
        for i in 0..<n {
            var vLuma = img[i]
            if sigma > 0 { vLuma += noiseTable[Int(rng.next() & 0xFFFF)] * sigma }
            out[i] = UInt8(max(0, min(255, vLuma.rounded())))
        }
        return LumaFrame(index: index, timestampSec: t0, originX: area.x, originY: area.y,
                         width: area.width, height: area.height, pixels: out)
    }

    /// Luma seen along ray `dir` from the camera at time t.
    func shade(dir: Vec3, t: Double, groundLuma: Double) -> Double {
        let origin = spec.camera.position
        let r = FixtureConstants.ballRadiusM
        let c = spec.ball.center(at: t)

        var bestT = Double.infinity
        var luma = groundLuma

        // Ball: ray–sphere.
        let oc = origin - c
        let b = oc.dot(dir)
        let disc = b * b - (oc.dot(oc) - r * r)
        if disc >= 0 {
            let th = -b - disc.squareRoot()
            if th > 0 {
                bestT = th
                let n = (origin + dir * th - c) * (1 / r)
                // Overhead light: bright on top, darker toward the limb.
                luma = spec.ballLuma * (0.45 + 0.55 * max(0, n.z))
            }
        }

        // Putter top.
        if let p = spec.putter, abs(dir.z) > 1e-9 {
            let tp = (p.topHeightM - origin.z) / dir.z
            if tp > 0, tp < bestT {
                let hit = origin + dir * tp
                if let pl = p.luma(x: hit.x, y: hit.y, t: t) {
                    bestT = tp
                    luma = pl
                }
            }
        }

        // Ground with contact shadow.
        if bestT == .infinity, abs(dir.z) > 1e-9 {
            let tg = -origin.z / dir.z
            let g = origin + dir * tg
            let dx = g.x - c.x, dy = g.y - c.y
            let d2 = (dx * dx + dy * dy) / (r * r)
            luma = groundLuma * (1 - spec.shadowStrength * exp(-d2 / 0.6))
        }
        return luma
    }

    /// Pixel bounding box of a world-space box, padded and clipped to the image.
    private func pixelBox(minX: Double, maxX: Double, minY: Double, maxY: Double, minZ: Double, maxZ: Double) -> (Int, Int, Int, Int)? {
        var us: [Double] = [], vs: [Double] = []
        let steps = 4
        for i in 0...steps {
            for j in 0...steps {
                for z in [minZ, maxZ] {
                    let x = minX + (maxX - minX) * Double(i) / Double(steps)
                    let y = minY + (maxY - minY) * Double(j) / Double(steps)
                    if let p = spec.camera.project(Vec3(x, y, z)) {
                        us.append(p.u)
                        vs.append(p.v)
                    }
                }
            }
        }
        guard let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max() else { return nil }
        let pad = 3.0
        let x0 = max(area.x, Int(floor(u0 - pad))), x1 = min(area.x + area.width - 1, Int(ceil(u1 + pad)))
        let y0 = max(area.y, Int(floor(v0 - pad))), y1 = min(area.y + area.height - 1, Int(ceil(v1 + pad)))
        guard x0 <= x1, y0 <= y1 else { return nil }
        return (x0, y0, x1, y1)
    }
}
