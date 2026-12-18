import Foundation
import XCTest
@testable import PuttCore
import PuttFixtures

/// The tracker on rendered putts: the owner's setup (iPhone overhead ~57 in up over a black
/// mat with two printed white lines 2.2 in apart), with putter, blur, noise and lens
/// distortion. The mat is calibrated from the printed crossings, as in the app.
final class BallTrackerTests: XCTestCase {
    static let inch = 0.0254
    static let spacing = 2.2 * inch

    /// Camera over the 2½ ft mark; the ball's spot (fixture origin) is the 1 ft mark.
    static func camera(heightIn: Double = 57) -> FixtureCamera {
        FixtureCamera(width: 1920, height: 1080, fx: 2500, fy: 2500, cx: 957, cy: 516,
                      distortion: .brown(k1: 0.072, k2: -0.187, p1: 0, p2: 0, k3: 0),
                      rotation: FixtureCamera.overheadRotation(tiltXRad: 0.02, tiltYRad: -0.015, yawRad: 0.01),
                      position: Vec3(18 * inch, 0.004, heightIn * inch), readoutSec: 0.02)
    }

    static let lens = LensIntrinsics(model: .standard, width: 1920, height: 1080,
                                     K: [2500, 0, 957, 0, 2500, 516, 0, 0, 1], distortion: [0.072, -0.187, 0, 0, 0])!

    /// The mat calibration the app would make: crossings at the 2, 3 and 4 ft marks.
    static func matCalibration(_ cam: FixtureCamera) throws -> MatCalibration {
        var rng = FixtureRNG(seed: 9)
        let xs = [12.0, 24, 36].map { $0 * inch }
        let world = xs.map { (x: $0, y: spacing / 2) } + xs.map { (x: $0, y: -spacing / 2) }
        let px = world.map { w -> Vec2 in
            let p = cam.project(Vec3(w.x, w.y, 0))!
            return Vec2(p.u + rng.gaussian() * 0.1, p.v + rng.gaussian() * 0.1)
        }
        let layout = try MarkerLayout.printedMat(lineSpacingM: spacing, tickPositionsM: [0, 12 * inch, 24 * inch]).get()
        return try MatCalibration.solve(layout: layout, crossesPx: px, lens: lens, lensCreatedAt: Date(),
                                        cameraID: "t", cameraName: "t", createdAt: Date()).get()
    }

    struct Run { var report: ShotReport?; var readyAt: Double?; var events: [String] }

    func putt(speed: Double, dirDeg: Double, fps: Double, exposure: Double, seed: UInt64 = 1,
              putter: Bool = true, ballAtStart: Bool = true, skidDecel: Double? = nil, rollDecel: Double = 0.6,
              rollFraction: Double? = nil, hiddenX: ClosedRange<Double>? = nil) throws -> (Run, FixtureTruth) {
        let cam = Self.camera()
        let mat = try Self.matCalibration(cam)
        let tracker = try XCTUnwrap(BallTracker(mat: mat, lens: Self.lens))
        if ProcessInfo.processInfo.environment["TRACKER_DEBUG"] != nil { tracker.debugLog = { print("DBG", $0) } }
        let impact = 1.2
        let ball = BallMotion(directionRad: dirDeg * .pi / 180, launchSpeedMps: speed, decelMps2: rollDecel, impactTimeSec: impact,
                              skidDecelMps2: skidDecel, rollFraction: rollFraction)
        let duration = impact + 1.3
        var spec = FixtureSpec(name: "t", camera: cam, ball: ball,
                               putter: putter ? PutterMotion(impactSpeedMps: speed / 1.3, impactTimeSec: impact,
                                                             impactFaceX: -FixtureConstants.ballRadiusM, centerY: 0) : nil,
                               fps: fps, frameCount: Int(duration * fps), startTimeSec: 0, exposureSec: exposure)
        spec.carpetLuma = 24
        spec.carpetTextureAmp = 4
        spec.noiseSigma = 3
        spec.seed = seed
        spec.matLines = [FixtureMatLine(y: Self.spacing / 2, widthM: 0.003, luma: 190),
                         FixtureMatLine(y: -Self.spacing / 2, widthM: 0.003, luma: 190)]
        let roi = tracker.roi
        spec.crop = PixelRect(x: roi.x, y: roi.y, width: roi.width, height: roi.height)
        let renderer = FixtureRenderer(spec: spec)
        var run = Run(report: nil, readyAt: nil, events: [])
        let ts = renderer.timestamps()
        let truthFrames = renderer.truth().frames
        for i in 0..<spec.frameCount {
            var frame = renderer.render(index: i, timestampSec: ts[i])
            if let h = hiddenX, h.contains(truthFrames[i].ballX) {
                // Something over the ball (a hand, a shadow): the frame shows no ball.
                var s2 = spec
                s2.ball.addressX = 5
                s2.putter = nil
                frame = FixtureRenderer(spec: s2).render(index: i, timestampSec: ts[i])
            }
            if !ballAtStart && ts[i] < 0.6 {
                // Empty mat first: render with the ball far away.
                var s2 = spec
                s2.ball.addressX = 5
                frame = FixtureRenderer(spec: s2).render(index: i, timestampSec: ts[i])
            }
            for e in tracker.process(pixels: frame.pixels, timestampSec: ts[i]) {
                switch e {
                case .ready: run.readyAt = ts[i]; run.events.append("ready")
                case .lost: run.events.append("lost")
                case .relearned: run.events.append("relearned")
                case .shot(let r): run.report = r; run.events.append("shot")
                }
            }
            if run.report != nil { break }
        }
        return (run, renderer.truth())
    }

    func check(_ label: String, speed: Double, dirDeg: Double, fps: Double, exposure: Double,
               putter: Bool = true, ballAtStart: Bool = true, skidDecel: Double? = nil, rollDecel: Double = 0.6,
               rollFraction: Double? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        let (run, truth) = try putt(speed: speed, dirDeg: dirDeg, fps: fps, exposure: exposure, putter: putter, ballAtStart: ballAtStart,
                                    skidDecel: skidDecel, rollDecel: rollDecel, rollFraction: rollFraction)
        guard let r = run.report else { return XCTFail("\(label): no shot (\(run.events))", file: file, line: line) }
        guard let m = r.measurement else { return XCTFail("\(label): rejected: \(r.rejection ?? "")", file: file, line: line) }
        // A ball launched with spin rolls at other than 5/7 of its launch speed: the tracker reports
        // the spin-free launch speed that rolls the same, roll speed × 7/5.
        // A clip without a skid (ball launched rolling) checks the roll: the tracker assumes every
        // real putt skids, so its launch speed reads 7/5-ish of that, by design.
        let f = skidDecel == nil ? 1 : (rollFraction ?? 5.0 / 7.0) / ShotFit.rollFraction
        let measured = skidDecel == nil ? m.rollOutSpeedMps : m.speedMps
        let speedErr = (measured - truth.launchSpeedMps * f) / (truth.launchSpeedMps * f) * 100
        let dirErr = Units.degrees(fromRadians: m.directionRad) - dirDeg
        print(String(format: "tracker %@: speed %.3f m/s (%+.2f%%), direction %+.3f° (err %+.3f°), %d points over %.2f s, line rms %.2f mm, along %.2f mm%@",
                     label, measured, speedErr, Units.degrees(fromRadians: m.directionRad), dirErr, m.pointCount,
                     m.spanSec, m.lineRmsM * 1000, m.alongRmsM * 1000, m.decelMps2.map { String(format: ", decel %.2f", $0) } ?? "")
              + (m.skidSec.map { String(format: ", skid %.3f s at %.2f, roll %.3f, direct %.3f", $0, m.skidDecelMps2 ?? 0, m.rollSpeedMps ?? 0, m.extrapolatedSpeedMps ?? 0) } ?? ""))
        XCTAssertLessThan(abs(speedErr), 3, label, file: file, line: line)
        XCTAssertLessThan(abs(dirErr), 0.5, label, file: file, line: line)
        XCTAssertEqual(r.address.map { ($0.mat - (r.points.first?.mat ?? $0.mat)).length < 0.2 }, true, label, file: file, line: line)
    }

    /// A real stroke on the owner's setup: empty mat, ball set down, putter with a wide white
    /// alignment stripe rests against the ball, backswing, impact. The tracker must follow the
    /// ball, not the stripe going back or through.
    func stripedPutterRun(speed: Double, dirDeg: Double, ballY: Double = 0, stripeM: Double = 0.02,
                          seed: UInt64 = 3, dropEvery: Int? = nil) throws -> (Run, FixtureTruth) {
        let cam = Self.camera()
        let mat = try Self.matCalibration(cam)
        let tracker = try XCTUnwrap(BallTracker(mat: mat, lens: Self.lens))
        if ProcessInfo.processInfo.environment["TRACKER_DEBUG"] != nil { tracker.debugLog = { print("DBG", $0) } }
        let impact = 2.6
        let ball = BallMotion(addressX: 0, addressY: ballY, directionRad: dirDeg * .pi / 180, launchSpeedMps: speed,
                              decelMps2: 0.6, impactTimeSec: impact)
        var putter = PutterMotion(impactSpeedMps: speed / 1.3, impactTimeSec: impact,
                                  impactFaceX: -FixtureConstants.ballRadiusM, centerY: ballY)
        putter.alignmentLineWidthM = stripeM
        putter.alignmentLineLuma = 235
        putter.arriveSec = 1.3
        putter.backswingM = 0.15
        let fps = 60.0, duration = impact + 1.3
        var spec = FixtureSpec(name: "t", camera: cam, ball: ball, putter: putter, fps: fps,
                               frameCount: Int(duration * fps), startTimeSec: 0, exposureSec: 1.0 / 120)
        spec.carpetLuma = 24
        spec.carpetTextureAmp = 4
        spec.noiseSigma = 3
        spec.seed = seed
        spec.matLines = [FixtureMatLine(y: Self.spacing / 2, widthM: 0.003, luma: 190),
                         FixtureMatLine(y: -Self.spacing / 2, widthM: 0.003, luma: 190)]
        let roi = tracker.roi
        spec.crop = PixelRect(x: roi.x, y: roi.y, width: roi.width, height: roi.height)
        var empty = spec
        empty.ball.addressX = 5
        empty.putter = nil
        let renderer = FixtureRenderer(spec: spec), emptyRenderer = FixtureRenderer(spec: empty)
        var run = Run(report: nil, readyAt: nil, events: [])
        let ts = renderer.timestamps()
        for i in 0..<spec.frameCount {
            // Empty mat until 0.6 s, then the ball is set down; the putter arrives at 1.3 s.
            // `dropEvery`: before impact, every n-th frame the ball isn't seen (a passing shadow, noise).
            let drop = dropEvery.map { ts[i] < impact - 0.1 && i % $0 == 0 } ?? false
            let frame = ts[i] < 0.6 || drop ? emptyRenderer.render(index: i, timestampSec: ts[i]) : renderer.render(index: i, timestampSec: ts[i])
            for e in tracker.process(pixels: frame.pixels, timestampSec: ts[i]) {
                switch e {
                case .ready: run.readyAt = ts[i]; run.events.append("ready")
                case .lost: run.events.append("lost")
                case .relearned: run.events.append("relearned")
                case .shot(let r): run.report = r; run.events.append("shot")
                }
            }
            if run.report != nil { break }
        }
        return (run, renderer.truth())
    }

    func testWhiteStripedPutterWithBackswing() throws {
        for (speed, dir, stripe) in [(1.2, 0.0, 0.02), (2.0, 1.5, 0.03), (0.9, -1.0, 0.025)] {
            let (run, truth) = try stripedPutterRun(speed: speed, dirDeg: dir, stripeM: stripe)
            let label = String(format: "striped putter %.1f m/s %.1f°", speed, dir)
            guard let r = run.report else { XCTFail("\(label): no shot (\(run.events))"); continue }
            guard let m = r.measurement else { XCTFail("\(label): rejected: \(r.rejection ?? "") (\(run.events))"); continue }
            let speedErr = (m.rollOutSpeedMps - truth.launchSpeedMps) / truth.launchSpeedMps * 100
            let dirErr = Units.degrees(fromRadians: m.directionRad) - dir
            print(String(format: "tracker %@: speed %+.2f%%, direction err %+.3f°, %d points, events %@",
                         label, speedErr, dirErr, m.pointCount, run.events.joined(separator: ",")))
            XCTAssertLessThan(abs(speedErr), 3, label)
            XCTAssertLessThan(abs(dirErr), 0.5, label)
            XCTAssertEqual(run.events.first, "ready", label)
        }
    }

    /// Build 32 on the owner's mat: the ball sat on its spot for minutes and never went ready,
    /// because one odd frame restarted the 0.4 s wait. A ball missed every 12th frame (0.2 s)
    /// must still go ready and the putt measure.
    func testReadyDespiteOddFrames() throws {
        let (run, truth) = try stripedPutterRun(speed: 1.2, dirDeg: 0.5, dropEvery: 12)
        guard let r = run.report, let m = r.measurement else { return XCTFail("no putt: \(run.events)") }
        XCTAssertEqual(run.events.first, "ready")
        XCTAssertLessThan(run.readyAt ?? 99, 1.4, "ready too late")
        XCTAssertEqual(m.rollOutSpeedMps, truth.launchSpeedMps, accuracy: 0.03 * truth.launchSpeedMps)
    }

    func testIgnoresBallOffTheLines() throws {
        // A white thing beside the mat (a shoe, the rug): never becomes the ball.
        let (run, _) = try stripedPutterRun(speed: 1.2, dirDeg: 0, ballY: 0.17)
        XCTAssertNil(run.readyAt, "\(run.events)")
        XCTAssertNil(run.report?.measurement)
    }

    func testPuttsAt30fps() throws {
        try check("30 fps, 1.5 m/s, 1° left, 1/120 s", speed: 1.5, dirDeg: 1, fps: 30, exposure: 1.0 / 120)
        try check("30 fps, 2.5 m/s, 0.7° right, 1/60 s (dim room)", speed: 2.5, dirDeg: -0.7, fps: 30, exposure: 1.0 / 60)
        try check("30 fps, 0.8 m/s, straight, 1/60 s", speed: 0.8, dirDeg: 0, fps: 30, exposure: 1.0 / 60)
    }

    func testPuttsAt60fps() throws {
        try check("60 fps, 1.5 m/s, 2° right, 1/120 s", speed: 1.5, dirDeg: -2, fps: 60, exposure: 1.0 / 120)
        try check("60 fps, 3.5 m/s, 1.5° left, 1/250 s", speed: 3.5, dirDeg: 1.5, fps: 60, exposure: 1.0 / 250)
    }

    /// Real putts on the owner's mat skid at about 3 m/s² until they roll at 5/7 of the launch
    /// speed, then roll at about 0.25 m/s² (shot bundles of Dec 16 2026, build 30).
    func testSkidThenRoll() throws {
        try check("skid, 60 fps, 1.0 m/s, 1/120 s", speed: 1.0, dirDeg: -2, fps: 60, exposure: 1.0 / 120, skidDecel: 3, rollDecel: 0.25)
        try check("skid, 60 fps, 1.3 m/s, 1/120 s", speed: 1.3, dirDeg: 1, fps: 60, exposure: 1.0 / 120, skidDecel: 2.8, rollDecel: 0.25)
        try check("skid, 60 fps, 2.9 m/s (hard), 1/120 s", speed: 2.9, dirDeg: 0.5, fps: 60, exposure: 1.0 / 120, skidDecel: 3.6, rollDecel: 0.25)
        try check("skid, 30 fps, 1.3 m/s, 1/60 s", speed: 1.3, dirDeg: 0, fps: 30, exposure: 1.0 / 60, skidDecel: 3, rollDecel: 0.25)
        try check("skid, topspin (rolls at 0.8), 60 fps, 1.0 m/s", speed: 1.0, dirDeg: 0, fps: 60, exposure: 1.0 / 120,
                  skidDecel: 1.5, rollDecel: 0.25, rollFraction: 0.8)
    }

    /// Build 80: putts were lost for good where the ball crossed the printed 3 ft mark, a few
    /// frames after impact. A ball hidden for up to 0.2 s is picked up again past the gap.
    func testBallHiddenForAFewFramesIsPickedUpAgain() throws {
        let (run, truth) = try putt(speed: 2.4, dirDeg: 0.5, fps: 60, exposure: 1.0 / 250, skidDecel: 3.6, rollDecel: 0.25,
                                    hiddenX: 0.28...0.55)
        let r = try XCTUnwrap(run.report, "\(run.events)")
        let m = try XCTUnwrap(r.measurement, r.rejection ?? "")
        let addrX = try XCTUnwrap(r.address).mat.x
        XCTAssertGreaterThan((r.points.map(\.mat.x).max() ?? 0) - addrX, 0.6, "track ended at the gap")
        let err = (m.speedMps - truth.launchSpeedMps) / truth.launchSpeedMps
        print(String(format: "hidden 0.28–0.55 m: %d points, launch %.3f (truth %.3f, %+.2f %%)", m.pointCount, m.speedMps, truth.launchSpeedMps, 100 * err))
        XCTAssertLessThan(abs(err), 0.03)
    }

    func testBallPlacedAfterStart() throws {
        try check("ball put down after the app started", speed: 1.5, dirDeg: 0.5, fps: 30, exposure: 1.0 / 120, ballAtStart: false)
    }

    func testShotFitRejectsScatter() {
        var pts: [BallObservation] = []
        var rng = FixtureRNG(seed: 4)
        for k in 0..<10 {
            let t = Double(k) / 30
            pts.append(BallObservation(timestampSec: t, px: .zero, mat: Vec2(0.05 + 1.5 * t, rng.gaussian() * 0.01), areaPx: 1))
        }
        guard case .failure(let e) = ShotFit.fit(points: pts, address: .zero) else { return XCTFail("accepted a wobbly track") }
        XCTAssertTrue(e.description.hasPrefix("Re-hit"))
    }

    func testShotFitSkidThenRoll() throws {
        // Exact skid-then-roll points: the launch speed comes back, not a parabola's average.
        let v0 = 1.3, a1 = 3.0, a2 = 0.25, t0 = 0.3, ts = v0 * (2.0 / 7.0) / a1
        let pts = (3...50).map { k -> BallObservation in
            let dt = Double(k) / 60
            let s = dt <= ts ? v0 * dt - 0.5 * a1 * dt * dt
                : v0 * ts - 0.5 * a1 * ts * ts + (5.0 / 7.0) * v0 * (dt - ts) - 0.5 * a2 * (dt - ts) * (dt - ts)
            return BallObservation(timestampSec: t0 + dt, px: .zero, mat: Vec2(s, 0), areaPx: 1)
        }
        let m = try ShotFit.fit(points: pts, address: .zero).get()
        XCTAssertEqual(m.speedMps, v0, accuracy: 0.01 * v0)
        XCTAssertEqual(m.decelMps2 ?? 0, a2, accuracy: 0.02)
        XCTAssertEqual(m.skidDecelMps2 ?? 0, a1, accuracy: 0.2)
        XCTAssertEqual(m.skidSec ?? 0, ts, accuracy: 0.01)
        XCTAssertLessThan(m.alongRmsM, 0.0003)
        // The roll traced back to the address: v_R² + 2·a_roll·(skid distance).
        let vR = 5.0 / 7.0 * v0, sc = v0 * ts - 0.5 * a1 * ts * ts
        XCTAssertEqual(m.rollOutSpeedMps, (vR * vR + 2 * a2 * sc).squareRoot(), accuracy: 0.01 * vR)
    }

    /// Build 52: two "putts" with the ball untouched (the putter merging with it while lining up
    /// moved the blob 2 cm, 4–5 frames). They must read as nudges; every real putt the owner has
    /// sent must not, and neither may the earlier nudges (build 31 shots 5 and 6) be missed.
    func testFalsePuttsAreNudges() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/real-shots")
        let nudges: Set<String> = ["2026-12-16-build52-false-putts/shot-001.json", "2026-12-16-build52-false-putts/shot-002.json",
                                   "2026-12-16-build31/shot-005.json", "2026-12-16-build31/shot-006.json"]
        // Real putts lost after 2 frames (build 31 shots 2, 3): too few points to tell, skipped.
        let skip: Set<String> = ["2026-12-16-build31/shot-002.json", "2026-12-16-build31/shot-003.json"]
        var checked = 0
        for dir in try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() {
            let d = root.appendingPathComponent(dir)
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { continue }
            for f in files.sorted() where f.hasSuffix(".json") {
                let key = dir + "/" + f
                if skip.contains(key) { continue }
                let b = try ShotBundle.decode(Data(contentsOf: d.appendingPathComponent(f)))
                guard let a = b.report.address else { continue }
                XCTAssertEqual(BallTracker.isNudge(points: b.report.points, address: a), nudges.contains(key), key)
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 30)
    }

    /// Build 31 on the owner's mat, with tape readings of where each putt stopped. Before the fix
    /// putts whose skid was seen reported launch speed and the rest (slow or noisy ones) roll
    /// speed, so the mat fit mixed two scales (±30 %). On the roll-out speed both groups must
    /// agree and the tape must be predicted within 10 % RMS.
    func testRealPuttsTapeBuild31() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/real-shots/2026-12-16-build31")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var samples: [MeasuredRoll] = [], seen: [Double] = [], unseen: [Double] = []
        for f in files {
            let b = try ShotBundle.decode(Data(contentsOf: f))
            guard b.report.points.count >= ShotFit.minPoints else { continue }   // nudges / lost
            let label = f.lastPathComponent
            guard case .success(let m) = b.refit() else { XCTFail("\(label) rejected"); continue }
            let ratio = m.speedMps / m.rollOutSpeedMps
            print(String(format: "build31 %@: launch %.3f m/s, roll-out %.3f, ratio %.3f, skid %.3f s, roll decel %.3f, tape %@",
                         label, m.speedMps, m.rollOutSpeedMps, ratio, m.skidSec ?? -1, m.decelMps2 ?? -1,
                         b.measuredRestDistanceM.map { String(format: "%.3f m", $0) } ?? "-"))
            XCTAssertEqual(ratio, 1.32, accuracy: 0.06, label)
            guard let rest = b.measuredRestDistanceM else { continue }
            samples.append(MeasuredRoll(speedMps: m.rollOutSpeedMps, restDistanceM: rest))
            let a = m.rollOutSpeedMps * m.rollOutSpeedMps / (2 * rest)
            if (m.skidSec ?? 0) > 0 { seen.append(a) } else { unseen.append(a) }
        }
        XCTAssertGreaterThanOrEqual(samples.count, 8)
        let fit = try XCTUnwrap(MatSpeedFit.fit(samples))
        let mean = { (x: [Double]) in x.reduce(0, +) / Double(max(x.count, 1)) }
        print(String(format: "build31 mat: rolling resistance %.3f m/s² (stimp %.1f), tape RMS %.1f %%, skid seen %.3f vs not %.3f",
                     fit.rollingResistanceMps2, fit.stimpFt, fit.rmsRelativeError * 100, mean(seen), mean(unseen)))
        XCTAssertLessThan(fit.rmsRelativeError, 0.10)
        XCTAssertEqual(mean(seen) / mean(unseen), 1, accuracy: 0.15)
    }

    /// Build 52, the owner's firm-putt session. Above about 7 mph the ball skidded through the
    /// whole ~1 m in view (single deceleration 3.3–5.8 m/s²), and on others the view ended right
    /// after the skid, leaving a "roll" at 1–3 m/s². Build 52 read those as the roll and traced it
    /// back to the address at launch speed: roll-out about 1.4× too fast, distance about 2× too
    /// far (shot 6, 7.9 mph: 52 ft at stimp 10 vs 24 ft for shot 15 at the same launch speed).
    /// Every putt, seen rolling or not, must now roll out at the same fraction of launch speed.
    /// Build 59 (owner's 19:06 session) adds firm putts up to 13.6 mph.
    func testFirmPuttsRollOutLikeTheRest() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/real-shots")
        var files: [URL] = []
        for sub in ["2026-12-16-build52", "2026-12-16-build59", "2026-12-16-build61"] {
            files += try FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent(sub), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        var rolled: [Double] = [], skidOnly: [Double] = []
        var rejected61 = 0
        for f in files {
            let b = try ShotBundle.decode(Data(contentsOf: f))
            let label = f.deletingLastPathComponent().lastPathComponent + "/" + f.lastPathComponent
            // Build 59 shot 4: 6 points over 21 cm, scattered (rejected in the app too).
            if label.hasSuffix("build59/shot-004.json") { continue }
            guard case .success(let m) = b.refit() else {
                // Build 61 (raised camera): four putts seen for 2–3 frames or not straight, rejected in the app too.
                if label.hasPrefix("2026-12-16-build61") { rejected61 += 1 } else { XCTFail("\(label) rejected") }
                continue
            }
            let ratio = m.speedMps / m.rollOutSpeedMps
            let stimp10Ft = m.rollOutSpeedMps * m.rollOutSpeedMps / (2 * 0.549) / 0.3048
            print(String(format: "firm %@: launch %.2f mph, roll-out %.3f m/s, ratio %.3f, roll decel %@, skid %.3f s at %.2f, %.1f ft at stimp 10",
                         label, m.speedMps * 2.236936, m.rollOutSpeedMps, ratio, m.decelMps2.map { String(format: "%.2f", $0) } ?? "-",
                         m.skidSec ?? -1, m.skidDecelMps2 ?? -1, stimp10Ft))
            XCTAssertEqual(ratio, 1.33, accuracy: 0.07, label)
            XCTAssertGreaterThan(m.skidSec ?? 0, 0.05, label)
            if m.decelMps2 == nil { skidOnly.append(ratio) } else { rolled.append(ratio) }
        }
        XCTAssertLessThanOrEqual(rejected61, 4)
        XCTAssertGreaterThanOrEqual(skidOnly.count, 25)
        XCTAssertGreaterThanOrEqual(rolled.count, 45)
        let mean = { (x: [Double]) in x.reduce(0, +) / Double(max(x.count, 1)) }
        print(String(format: "builds 52, 59 and 61: launch/roll-out %.3f where the roll was seen (%d), %.3f skidding throughout (%d)",
                     mean(rolled), rolled.count, mean(skidOnly), skidOnly.count))
        XCTAssertEqual(mean(skidOnly) / mean(rolled), 1, accuracy: 0.04)
    }

    /// Build 59: the last sighting of nearly every putt was half a ball at the picture's left edge
    /// (12–29 px in), its center pulled back. Points within 1.5 ball radii of the edge are dropped
    /// before the fit.
    func testEdgeClippedPointsAreDropped() throws {
        let roi = PixelBox(x: 0, y: 524, width: 1530, height: 524)
        let pts = [1200.0, 800, 400, 100, 45, 13].enumerated().map { i, x in
            BallObservation(timestampSec: Double(i) / 60, px: Vec2(x, 800), mat: .zero, areaPx: 2000)
        }
        let kept = BallTracker.clearOfEdges(pts, roi: roi, ballRadiusPx: 26.6)
        XCTAssertEqual(kept.map(\.px.x), [1200, 800, 400, 100, 45])
        // And on the real putts: every edge point found, the rest kept.
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/real-shots/2026-12-16-build59")
        var dropped = 0
        for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where f.pathExtension == "json" {
            let b = try ShotBundle.decode(Data(contentsOf: f))
            let kept = BallTracker.clearOfEdges(b.report.points, roi: b.roi, ballRadiusPx: b.ballRadiusPx)
            XCTAssertTrue(kept.allSatisfy { $0.px.x >= 1.5 * b.ballRadiusPx }, f.lastPathComponent)
            // The last one or two sightings only (slow putts end with two near the edge).
            XCTAssertLessThanOrEqual(b.report.points.count - kept.count, 2, f.lastPathComponent)
            dropped += b.report.points.count - kept.count
        }
        XCTAssertGreaterThanOrEqual(dropped, 12)
    }

    /// The owner's real putts from build 30: hard ones were rejected ("timing uneven") because
    /// one parabola can't follow a skid. They must fit now, tightly.
    func testRealPuttsFit() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/real-shots/2026-12-16")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThanOrEqual(files.count, 5)
        for f in files {
            let b = try ShotBundle.decode(Data(contentsOf: f))
            let label = f.lastPathComponent
            guard case .success(let m) = b.refit() else {
                XCTFail("\(label) rejected"); continue
            }
            print(String(format: "real %@: %.3f m/s (%.1f mph; direct %.3f), %+.2f°, along %.2f mm, roll %.2f, skid %.3f s at %.2f",
                         label, m.speedMps, m.speedMps * 2.236936, m.extrapolatedSpeedMps ?? -1, Units.degrees(fromRadians: m.directionRad),
                         m.alongRmsM * 1000, m.decelMps2 ?? -1, m.skidSec ?? -1, m.skidDecelMps2 ?? -1))
            XCTAssertLessThan(m.alongRmsM, 0.0015, label)
            XCTAssertLessThan(m.lineRmsM, 0.0025, label)
            XCTAssertGreaterThan(m.skidSec ?? 0, 0.05, label)
        }
    }

    func testShotFitExactRoll() throws {
        // Constant deceleration from the address: speed and direction come back exactly.
        let v0 = 1.8, a = 0.7, dir = 0.02, t0 = 0.3
        let pts = (1...14).map { k -> BallObservation in
            let dt = Double(k) / 30
            let s = v0 * dt - 0.5 * a * dt * dt
            return BallObservation(timestampSec: t0 + dt, px: .zero, mat: Vec2(s * cos(dir), s * sin(dir)), areaPx: 1)
        }
        let m = try ShotFit.fit(points: pts, address: .zero).get()
        XCTAssertEqual(m.rollOutSpeedMps, v0, accuracy: 1e-6)
        // No skid seen: launch speed assumes one ended before the first point.
        let vRoll = v0 / (1 + (49.0 / 25 - 1) * a / ShotFit.nominalSkidDecelMps2).squareRoot()
        XCTAssertEqual(m.rollSpeedMps ?? 0, vRoll, accuracy: 1e-6)
        XCTAssertEqual(m.speedMps, vRoll * 7 / 5, accuracy: 1e-6)
        XCTAssertEqual(m.directionRad, dir, accuracy: 1e-9)
        XCTAssertEqual(m.impactTimeSec, t0, accuracy: 1e-6)
        XCTAssertEqual(m.decelMps2 ?? 0, a, accuracy: 1e-6)
    }
}
