import AVFoundation
import PuttCore

/// Live camera frames with host-clock timestamps. Picks the highest frame rate at ≥ 1080p and
/// locks it. Frames and drops are delivered on `queue`, never the main thread (rule 6).
final class LiveFrameSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum StartError: LocalizedError {
        case cannotOpen(String)
        case noUsableFormat

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let why): return "Couldn't open the camera: \(why)"
            case .noUsableFormat: return "The camera offers no usable video format."
            }
        }
    }

    let device: AVCaptureDevice
    let queue = DispatchQueue(label: "piw.capture", qos: .userInteractive)

    /// Called on `queue` for each delivered frame.
    var onFrame: ((Frame) -> Void)?
    /// Called on `queue` for each frame the capture pipeline dropped.
    var onDrop: (() -> Void)?

    /// The mode in use once started.
    private(set) var mode: CameraMode?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private var frameIndex = 0

    init(device: AVCaptureDevice) {
        self.device = device
        super.init()
    }

    /// For a preview layer on the TV. Don't reconfigure it from outside.
    var captureSession: AVCaptureSession { session }

    /// Locks focus where it is now, if the camera allows it (focus breathing changes the lens
    /// slightly). Returns whether focus is locked.
    func lockFocus() -> Bool {
        guard device.isFocusModeSupported(.locked) else { return false }
        do {
            try device.lockForConfiguration()
            device.focusMode = .locked
            device.unlockForConfiguration()
            return true
        } catch {
            return false
        }
    }

    /// Keep late frames (queue them) instead of discarding. TRACKING.md §4: off while tracking.
    var discardsLateFrames: Bool {
        get { output.alwaysDiscardsLateVideoFrames }
        set { output.alwaysDiscardsLateVideoFrames = newValue }
    }

    func start() throws {
        // Center Stage (Continuity Camera) pans and zooms the picture, which would break every
        // calibration. The app takes control of it and keeps it off.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
        let input: AVCaptureDeviceInput
        do { input = try AVCaptureDeviceInput(device: device) } catch { throw StartError.cannotOpen(error.localizedDescription) }

        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw StartError.cannotOpen("the session rejected this camera")
        }
        session.addInput(input)
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: piwPixelFormat]
        output.alwaysDiscardsLateVideoFrames = false
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw StartError.cannotOpen("the session rejected the video output")
        }
        session.addOutput(output)
        session.commitConfiguration()

        // Choose and lock the format after the session is configured, so no preset overrides it.
        let candidates = device.formats.map { format -> (AVCaptureDevice.Format, CameraMode, AVFrameRateRange?) in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let best = format.videoSupportedFrameRateRanges.max { $0.maxFrameRate < $1.maxFrameRate }
            return (format, CameraMode(width: Int(dims.width), height: Int(dims.height), maxFps: best?.maxFrameRate ?? 0), best)
        }
        guard let target = CameraModeSelector.best(from: candidates.map(\.1)),
              let chosen = candidates.first(where: { $0.1 == target }),
              let range = chosen.2 else { throw StartError.noUsableFormat }
        do {
            try device.lockForConfiguration()
        } catch {
            throw StartError.cannotOpen("couldn't lock the camera format: \(error.localizedDescription)")
        }
        let format = chosen.0, frameDuration = range.minFrameDuration
        func apply() {
            if device.activeFormat != format { device.activeFormat = format }
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
        }
        apply()
        mode = target
        frameIndex = 0
        // macOS can reset the format and frame rate when the session starts. Hold the
        // configuration lock across startRunning, re-apply, then release it.
        queue.async { [session, device] in
            session.startRunning()
            apply()
            device.unlockForConfiguration()
        }
    }

    /// What the camera reports it is doing right now (call from `queue`).
    var activeDescription: String {
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        func fps(_ d: CMTime) -> String {
            let sec = CMTimeGetSeconds(d)
            return sec > 0 && sec.isFinite ? String(format: "%.2f", 1 / sec) : "?"
        }
        return "\(dims.width)×\(dims.height), frame rate locked \(fps(device.activeVideoMinFrameDuration))–\(fps(device.activeVideoMaxFrameDuration)) fps"
    }

    func stop() {
        queue.async { [session] in session.stopRunning() }
    }

    // MARK: AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let frame = Frame(pixelBuffer: pb, timestampSec: sampleBuffer.presentationSeconds, index: frameIndex)
        frameIndex += 1
        onFrame?(frame)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onDrop?()
    }
}
