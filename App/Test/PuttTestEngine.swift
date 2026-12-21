import AVFoundation
import CoreGraphics
import PuttCore

/// Runs the ball tracker on live frames (CLAUDE.md rule 6): the capture queue only copies the
/// tracking zone's luma and counts frames; the tracker runs on its own vision queue. Results go
/// to the main thread through the callbacks.
final class PuttTestEngine: @unchecked Sendable {
    /// What the screen draws, captured on the vision queue after each frame.
    struct Snapshot {
        var state: BallTracker.State
        var ball: Vec2?
        var address: Vec2?
        var track: [Vec2]
        /// Why the tracker isn't ready yet (searching only).
        var note: String?
    }

    struct Timing {
        var deliveredFps: Double
        var medianFps: Double
        var dropped: Int
        var gaps: Int
        var skippedByTracker: Int
        var frames: Int
    }

    let tracker: BallTracker
    var onPreview: ((CGImage, Int, Int) -> Void)?
    var onUpdate: (([BallTracker.Event], Snapshot) -> Void)?
    var onTiming: ((Timing) -> Void)?

    private let vision = DispatchQueue(label: "piw.vision", qos: .userInitiated)
    private let lock = NSLock()
    private var pending = 0
    private var skipped = 0
    private var resetRequested = false
    // Capture queue only.
    private var monitor = FrameTimingMonitor(windowSize: 180)
    private var frameCount = 0
    private var lastTimingSec = 0.0
    private var lastSnapshotState: BallTracker.State?

    init(tracker: BallTracker) {
        self.tracker = tracker
    }

    /// The putter's launch profile for the fit (build 82), applied on the vision queue.
    func setProfile(_ p: LaunchProfile) {
        vision.async { [self] in tracker.launchProfile = p }
    }

    /// Relearn the empty mat (on the next frame).
    func requestReset() {
        lock.lock()
        resetRequested = true
        lock.unlock()
    }

    var latestTiming: Timing? {
        lock.lock()
        defer { lock.unlock() }
        return timing
    }
    private var timing: Timing?

    /// Capture queue.
    func frameDropped() { monitor.frameDropped() }

    /// Capture queue.
    func frameArrived(_ frame: Frame) {
        monitor.frameDelivered(timestampSec: frame.timestampSec)
        frameCount += 1
        if frame.timestampSec - lastTimingSec >= 0.5, let s = monitor.recent {
            lastTimingSec = frame.timestampSec
            lock.lock()
            let t = Timing(deliveredFps: s.deliveredFps, medianFps: s.medianFps, dropped: monitor.reportedDrops,
                           gaps: s.gapCount, skippedByTracker: skipped, frames: monitor.totalFrames)
            timing = t
            lock.unlock()
            onTiming?(t)
        }
        let pb = frame.pixelBuffer
        if frameCount % 6 == 0, let (cg, w, h) = Self.preview(pb) { onPreview?(cg, w, h) }
        guard let roiPixels = Self.copy(pb, tracker.roi) else { return }
        lock.lock()
        if pending >= 6 {
            skipped += 1
            lock.unlock()
            return
        }
        pending += 1
        lock.unlock()
        let t = frame.timestampSec
        let fc = frameCount
        vision.async { [self] in
            lock.lock()
            let doReset = resetRequested
            resetRequested = false
            lock.unlock()
            if doReset { tracker.reset() }
            let events = tracker.process(pixels: roiPixels, timestampSec: t)
            let snap = Snapshot(state: tracker.state, ball: tracker.lastBall?.px, address: tracker.address?.px,
                                track: tracker.track.map(\.px),
                                note: tracker.state == .searching ? tracker.searchNote : nil)
            lock.lock()
            pending -= 1
            lock.unlock()
            // Publish on change, on events, and while there's something moving to draw.
            if !events.isEmpty || snap.state != lastSnapshotState || snap.state == .tracking || fc % 3 == 0 {
                lastSnapshotState = snap.state
                onUpdate?(events, snap)
            }
        }
    }

    /// The tracking zone's luma, row-major, no padding.
    static func copy(_ pb: CVPixelBuffer, _ roi: PixelBox) -> [UInt8]? {
        guard CVPixelBufferGetPlaneCount(pb) >= 1,
              CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        guard roi.x >= 0, roi.y >= 0, roi.x + roi.width <= w, roi.y + roi.height <= h else { return nil }
        var out = [UInt8](repeating: 0, count: roi.width * roi.height)
        out.withUnsafeMutableBytes { dst in
            guard let d = dst.baseAddress else { return }
            for row in 0..<roi.height {
                memcpy(d + row * roi.width, base + (roi.y + row) * bpr + roi.x, roi.width)
            }
        }
        return out
    }

    /// Half-size gray picture for the screen.
    static func preview(_ pb: CVPixelBuffer) -> (CGImage, Int, Int)? {
        guard CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let hw = w / 2, hh = h / 2
        var out = [UInt8](repeating: 0, count: hw * hh)
        let src = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<hh {
            let row = src + 2 * y * bpr
            for x in 0..<hw { out[y * hw + x] = row[2 * x] }
        }
        guard let provider = CGDataProvider(data: Data(out) as CFData),
              let cg = CGImage(width: hw, height: hh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: hw,
                               space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return (cg, w, h)
    }
}
