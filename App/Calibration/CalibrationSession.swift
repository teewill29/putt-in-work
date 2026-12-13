import AppKit
import AVFoundation
import PuttBridge
import PuttCore

/// What the TV shows while collecting.
struct CalibrationSnapshot: Equatable {
    var cornersPx: [CGPoint] = []
    var observation: CalibrationViewCollector.Observation = .noBoard
    var viewCount = 0
    var coveredCells: [Bool] = []
    var status: CalibrationViewCollector.Status = .needViews(have: 0, need: 15)
    var detectMs = 0.0
    var motionPxPerSec: Double?
    var imageSize = CGSize(width: 1920, height: 1080)
}

/// Live lens calibration (TRACKING.md section 2). A checkerboard is shown on the Mac's screen;
/// the golfer moves and tilts the laptop under the fixed camera while this collects still,
/// varied views that reach the frame's edges, then fits the lens and saves it.
@MainActor
final class CalibrationSession: ObservableObject {
    enum Phase: Equatable {
        case starting
        case collecting
        case fitting
        case done(summary: String, quality: CalibrationQuality, file: String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .starting
    @Published private(set) var snapshot = CalibrationSnapshot()
    @Published private(set) var cameraLine = ""

    let board: CheckerboardSpec
    let config: CalibrationViewCollector.Config
    let source: LiveFrameSource
    let fisheye: Bool
    private let cameraName: String
    private let cameraID: String
    private let worker: CalibrationWorker
    private var focusLocked = false

    init?(cameraID: String, board: CheckerboardSpec, fisheye: Bool) {
        guard let device = AVCaptureDevice(uniqueID: cameraID) else { return nil }
        self.board = board
        self.fisheye = fisheye
        self.cameraID = cameraID
        cameraName = device.localizedName
        source = LiveFrameSource(device: device)
        let cfg = CalibrationViewCollector.Config()
        config = cfg
        worker = CalibrationWorker(board: board, config: cfg)
        snapshot = CalibrationSnapshot(coveredCells: Array(repeating: false, count: cfg.gridCols * cfg.gridRows),
                                       status: .needViews(have: 0, need: cfg.minViews))
    }

    var gridCols: Int { config.gridCols }
    var gridRows: Int { config.gridRows }

    func start() {
        worker.onUpdate = { [weak self] snap in
            Task { @MainActor in
                guard let self, self.phase == .collecting else { return }
                self.snapshot = snap
            }
        }
        worker.onCapture = { DispatchQueue.main.async { NSSound(named: "Tink")?.play() } }
        source.discardsLateFrames = true
        let worker = self.worker
        source.onFrame = { frame in worker.frameArrived(frame) }
        do {
            try source.start()
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        cameraLine = "\(cameraName), \(source.mode?.description ?? "?")"
        let src = source
        src.queue.async { [weak self] in
            let locked = src.lockFocus()
            Task { @MainActor in self?.focusLocked = locked }
        }
        phase = .collecting
    }

    func stop() {
        source.onFrame = nil
        source.stop()
    }

    /// Drops the views collected so far and starts collecting again.
    func restart() {
        worker.reset()
        snapshot = CalibrationSnapshot(coveredCells: Array(repeating: false, count: config.gridCols * config.gridRows),
                                       status: .needViews(have: 0, need: config.minViews))
        switch phase {
        case .done, .failed: phase = .collecting
        default: break
        }
    }

    /// Set briefly when Return is pressed before the requirements are met.
    @Published private(set) var notReadyAt: Date?

    /// Fits the lens from the views collected so far and saves it. Refused until the collector
    /// is ready (enough views, coverage and tilt): a fit from too few or too flat views can show
    /// a tiny error with a badly wrong focal length.
    func calibrate() {
        guard phase == .collecting else { return }
        guard snapshot.status == .ready else {
            notReadyAt = Date()
            return
        }
        phase = .fitting
        let name = cameraName, id = cameraID, fisheye = self.fisheye, board = self.board
        worker.withCollector { [weak self] c in
            let result: Result<LensCalibration, PuttError>
            if let c, c.status == .ready {
                result = Self.fit(c, board: board, fisheye: fisheye, cameraName: name, cameraID: id)
            } else {
                result = .failure(PuttError("Not ready yet: more views, coverage or tilt needed."))
            }
            Task { @MainActor in self?.finish(result) }
        }
    }

    nonisolated private static func fit(_ c: CalibrationViewCollector, board: CheckerboardSpec, fisheye: Bool,
                                        cameraName: String, cameraID: String) -> Result<LensCalibration, PuttError> {
        func run(_ views: [[Vec2]]) -> PIWLensCalibration {
            PIWOpenCV.calibrateLens(withViews: views.map { $0.flatMap { [NSNumber(value: $0.x), NSNumber(value: $0.y)] } },
                                    cols: board.cols, rows: board.rows, squareSizeM: board.squareSizeM,
                                    width: c.width, height: c.height, fisheye: fisheye)
        }
        var views = c.views
        var r = run(views)
        guard r.ok else { return .failure(PuttError("Calibration failed: \(r.error)")) }
        let bad = CalibrationOutliers.indices(perViewRmsPx: r.perViewRmsPx.map(\.doubleValue))
        if !bad.isEmpty {
            views = views.enumerated().filter { !bad.contains($0.offset) }.map(\.element)
            let refit = run(views)
            guard refit.ok else { return .failure(PuttError("Calibration failed after dropping outliers: \(refit.error)")) }
            r = refit
        }
        guard let lens = LensIntrinsics(model: fisheye ? .fisheye : .standard, width: c.width, height: c.height,
                                        K: r.cameraMatrix.map(\.doubleValue), distortion: r.distortion.map(\.doubleValue)) else {
            return .failure(PuttError("Calibration returned an invalid lens."))
        }
        var covered = Array(repeating: false, count: c.coveredCells.count)
        for v in views { for p in v { if let i = c.cell(of: p) { covered[i] = true } } }
        let coverage = Double(covered.filter { $0 }.count) / Double(max(1, covered.count))
        var cal = LensCalibration(intrinsics: lens, rmsPx: r.rmsPx, perViewRmsPx: r.perViewRmsPx.map(\.doubleValue),
                                  board: board, coverage: coverage, cameraName: cameraName, cameraID: cameraID,
                                  createdAt: Date(), viewsPx: views.map { $0.flatMap { [$0.x, $0.y] } },
                                  droppedViews: bad.count)
        cal.focalStdPx = r.focalStdPx >= 0 ? r.focalStdPx : nil
        return .success(cal)
    }

    private func finish(_ result: Result<LensCalibration, PuttError>) {
        switch result {
        case .failure(let e):
            phase = .failed(e.description)
        case .success(let cal):
            let q = cal.quality
            var lines = [
                String(format: "Fit error %.2f px (%@) from %d views", cal.rmsPx, q.rawValue, cal.viewCount),
                String(format: "Coverage %.0f%%, focal length %.1f px, center %.1f, %.1f",
                       cal.coverage * 100, cal.intrinsics.fx, cal.intrinsics.cx, cal.intrinsics.cy),
            ]
            if cal.droppedViews > 0 { lines.append("Dropped \(cal.droppedViews) bad view(s)") }
            lines.append(focusLocked ? "Focus was locked" : "This camera doesn't allow focus lock")
            guard cal.isUsable else {
                let why = cal.viewCount < LensCalibration.minViews
                    ? "Too many views were blurred or glary and got dropped. Press R and start over: hold still for each click, no glare."
                    : "Too poor to use. Press R and start over: hold still for each view and avoid glare."
                phase = .failed(([why] + lines).joined(separator: "\n"))
                return
            }
            do {
                let url = try CalibrationStore.save(cal)
                phase = .done(summary: lines.joined(separator: "\n"), quality: q, file: url.path)
            } catch {
                phase = .failed("Couldn't save the calibration: \(error.localizedDescription)")
            }
        }
    }
}

/// Detection off the main thread. Frames arrive on the capture queue; at most one is analyzed
/// at a time on `queue` and the rest are skipped. The collector is only touched on `queue`.
final class CalibrationWorker: @unchecked Sendable {
    var onUpdate: ((CalibrationSnapshot) -> Void)?
    var onCapture: (() -> Void)?

    private let board: CheckerboardSpec
    private let config: CalibrationViewCollector.Config
    private let queue = DispatchQueue(label: "piw.calibration", qos: .userInitiated)
    private var collector: CalibrationViewCollector?
    private let busyLock = NSLock()
    private var busy = false

    init(board: CheckerboardSpec, config: CalibrationViewCollector.Config) {
        self.board = board
        self.config = config
    }

    /// Capture queue.
    func frameArrived(_ frame: Frame) {
        busyLock.lock()
        let skip = busy
        busy = true
        busyLock.unlock()
        if skip { return }
        guard let luma = LumaCopy(frame.pixelBuffer) else { return clearBusy() }
        queue.async { [self] in
            analyze(luma, t: frame.timestampSec)
            clearBusy()
        }
    }

    func reset() { queue.async { [self] in collector?.removeAll() } }

    /// Runs `body` on the work queue with the current collector.
    func withCollector(_ body: @escaping @Sendable (CalibrationViewCollector?) -> Void) {
        queue.async { [self] in body(collector) }
    }

    private func clearBusy() {
        busyLock.lock()
        busy = false
        busyLock.unlock()
    }

    private func analyze(_ luma: LumaCopy, t: Double) {
        if collector?.width != luma.width || collector?.height != luma.height {
            collector = CalibrationViewCollector(width: luma.width, height: luma.height, board: board, config: config)
        }
        guard var c = collector else { return }
        let start = DispatchTime.now().uptimeNanoseconds
        let quick = luma.findBoard(cols: board.cols, rows: board.rows, quick: true)
        var obs = c.observe(corners: quick, timestampSec: t)
        var shown = quick ?? []
        if obs == .capture {
            if let accurate = luma.findBoard(cols: board.cols, rows: board.rows, quick: false), c.accept(accurate) {
                shown = accurate
                onCapture?()
            } else {
                c.accept([])  // marks this hold as used, so a failed accurate pass isn't retried every frame
                obs = .alreadyHave
            }
        }
        collector = c
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        onUpdate?(CalibrationSnapshot(cornersPx: shown.map { CGPoint(x: $0.x, y: $0.y) }, observation: obs,
                                      viewCount: c.views.count, coveredCells: c.coveredCells, status: c.status,
                                      detectMs: ms, motionPxPerSec: c.lastMotionPxPerSec,
                                      imageSize: CGSize(width: luma.width, height: luma.height)))
    }
}

/// A copy of a frame's luma plane, so detection can run while capture continues.
struct LumaCopy {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let data: Data

    init?(_ pb: CVPixelBuffer) {
        guard CVPixelBufferGetPlaneCount(pb) >= 1,
              CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        width = CVPixelBufferGetWidthOfPlane(pb, 0)
        height = CVPixelBufferGetHeightOfPlane(pb, 0)
        bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        data = Data(bytes: base, count: bytesPerRow * height)
    }

    func findBoard(cols: Int, rows: Int, quick: Bool) -> [Vec2]? {
        let xy: [NSNumber]? = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let p = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return PIWOpenCV.findChessboard(inLuma: p, width: width, height: height, bytesPerRow: bytesPerRow,
                                            cols: cols, rows: rows, quick: quick)
        }
        guard let xy, xy.count == cols * rows * 2 else { return nil }
        return stride(from: 0, to: xy.count, by: 2).map { Vec2(xy[$0].doubleValue, xy[$0 + 1].doubleValue) }
    }
}
