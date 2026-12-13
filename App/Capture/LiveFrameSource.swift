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

    /// Keep late frames (queue them) instead of discarding. TRACKING.md §4: off while tracking.
    var discardsLateFrames: Bool {
        get { output.alwaysDiscardsLateVideoFrames }
        set { output.alwaysDiscardsLateVideoFrames = newValue }
    }

    func start() throws {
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
            device.activeFormat = chosen.0
            device.activeVideoMinFrameDuration = range.minFrameDuration
            device.activeVideoMaxFrameDuration = range.minFrameDuration
            device.unlockForConfiguration()
        } catch {
            throw StartError.cannotOpen("couldn't lock the camera format: \(error.localizedDescription)")
        }
        mode = target
        frameIndex = 0
        queue.async { [session] in session.startRunning() }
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
