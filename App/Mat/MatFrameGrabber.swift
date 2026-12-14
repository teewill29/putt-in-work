import AVFoundation
import CoreGraphics
import PuttCore

/// Copies camera frames for mat setup off the capture queue: a gray preview a few times a
/// second, and bursts of frames for measuring the crosses (CLAUDE.md rule 6).
final class MatFrameGrabber: @unchecked Sendable {
    /// Called on a background queue with a preview image (about 8 per second).
    var onPreview: ((CGImage, Int, Int) -> Void)?

    private let lock = NSLock()
    private var frameCount = 0
    private var pending: [(count: Int, frames: [GrayImage], done: ([GrayImage]) -> Void)] = []
    private var waits: [(remaining: Int, done: () -> Void)] = []
    private let work = DispatchQueue(label: "piw.mat", qos: .userInitiated)

    /// Capture queue.
    func frameArrived(_ frame: Frame) {
        lock.lock()
        frameCount += 1
        var ready: [() -> Void] = []
        for i in waits.indices { waits[i].remaining -= 1 }
        waits.removeAll { item in
            if item.remaining <= 0 { ready.append(item.done); return true }
            return false
        }
        let wantPreview = frameCount % 7 == 0
        let wantBurst = !pending.isEmpty
        lock.unlock()
        for done in ready { work.async { done() } }
        guard wantPreview || wantBurst, let img = Self.gray(frame.pixelBuffer) else { return }
        if wantBurst {
            lock.lock()
            var finished: [(([GrayImage]) -> Void, [GrayImage])] = []
            for i in pending.indices { pending[i].frames.append(img) }
            pending.removeAll { item in
                if item.frames.count >= item.count { finished.append((item.done, item.frames)); return true }
                return false
            }
            lock.unlock()
            for (done, frames) in finished { work.async { done(frames) } }
        }
        if wantPreview, let cg = Self.cgImage(img) { onPreview?(cg, img.width, img.height) }
    }

    /// Runs `done` on the work queue after `count` more frames (without keeping them).
    func afterFrames(_ count: Int, done: @escaping () -> Void) {
        lock.lock()
        waits.append((remaining: count, done: done))
        lock.unlock()
    }

    /// The next `count` frames, delivered on the work queue.
    func nextFrames(_ count: Int, done: @escaping ([GrayImage]) -> Void) {
        lock.lock()
        pending.append((count: count, frames: [], done: done))
        lock.unlock()
    }

    /// Finds the crosses near `guesses` in each of the next `frames` frames and averages them.
    /// Delivered on the work queue: per cross, the mean center and the frame-to-frame spread,
    /// or why it wasn't found.
    func measureCrosses(near guesses: [Vec2], lens: LensIntrinsics?, frames: Int = 6,
                        config: TapeCrossFinder.Config = TapeCrossFinder.Config(),
                        done: @escaping ([Result<(center: Vec2, spreadPx: Double), PuttError>]) -> Void) {
        nextFrames(frames) { imgs in
            let results = guesses.map { guess -> Result<(center: Vec2, spreadPx: Double), PuttError> in
                var centers: [Vec2] = []
                var lastError = PuttError("Not found.")
                for img in imgs {
                    switch TapeCrossFinder.find(in: img, near: guess, lens: lens, config: config) {
                    case .success(let c): centers.append(c.centerPx)
                    case .failure(let e): lastError = e
                    }
                }
                guard centers.count * 2 > imgs.count else { return .failure(lastError) }
                var mean = Vec2.zero
                for c in centers { mean += c }
                mean = mean / Double(centers.count)
                let spread = centers.map { ($0 - mean).length }.max() ?? 0
                return .success((mean, spread))
            }
            done(results)
        }
    }

    static func gray(_ pb: CVPixelBuffer) -> GrayImage? {
        guard CVPixelBufferGetPlaneCount(pb) >= 1,
              CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let bytes = [UInt8](UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: bpr * h))
        return GrayImage(width: w, height: h, bytesPerRow: bpr, pixels: bytes)
    }

    static func cgImage(_ img: GrayImage) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(img.pixels) as CFData) else { return nil }
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: img.bytesPerRow, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
