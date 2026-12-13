import AppKit
import AVFoundation
import PuttCore
import SwiftUI
import UniformTypeIdentifiers

/// Step-5 check: real fps and drops from a live camera, and frame timing of a recorded file.
@MainActor
final class SourceCheckModel: ObservableObject {
    @Published var liveStatus = "Not running"
    @Published var liveLines: [String] = []
    @Published var running = false
    @Published var fileStatus = "No file analyzed"
    @Published var fileLines: [String] = []
    @Published var readingFile = false

    private var source: LiveFrameSource?

    func startLive(deviceID: String) {
        stopLive()
        guard let device = AVCaptureDevice(uniqueID: deviceID) else {
            liveStatus = "Camera not found"
            return
        }
        let src = LiveFrameSource(device: device)
        var monitor = FrameTimingMonitor(windowSize: 180)
        var lastPublish = 0.0
        src.onDrop = { monitor.frameDropped() }
        src.onFrame = { [weak self, weak src] frame in
            monitor.frameDelivered(timestampSec: frame.timestampSec)
            // Publish twice a second; all monitor state stays on the capture queue.
            guard frame.timestampSec - lastPublish >= 0.5 else { return }
            lastPublish = frame.timestampSec
            let snapshot = monitor
            let w = CVPixelBufferGetWidth(frame.pixelBuffer), h = CVPixelBufferGetHeight(frame.pixelBuffer)
            let active = src?.activeDescription ?? "?"
            Task { @MainActor in self?.publish(snapshot, width: w, height: h, active: active) }
        }
        do {
            try src.start()
            source = src
            running = true
            liveStatus = "Running: \(device.localizedName), requested \(src.mode?.description ?? "?")"
            liveLines = ["Waiting for frames…"]
        } catch {
            liveStatus = error.localizedDescription
        }
    }

    func stopLive() {
        source?.stop()
        source = nil
        running = false
        liveStatus = "Not running"
    }

    private func publish(_ m: FrameTimingMonitor, width: Int, height: Int, active: String) {
        guard running else { return }
        guard let s = m.recent else { return }
        liveLines = [
            "Camera reports: \(active)",
            "Frames: \(width)×\(height), \(m.totalFrames) delivered",
            String(format: "Delivered fps (last %d frames): %.2f", s.frameCount, s.deliveredFps),
            String(format: "Median-interval fps: %.2f", s.medianFps),
            "Dropped (reported by macOS): \(m.reportedDrops)",
            "Gaps in timestamps (last \(s.frameCount)): \(s.gapCount), about \(s.inferredDrops) frames missing",
            String(format: "Interval jitter: %.2f ms", s.intervalJitterSec * 1000),
        ]
    }

    func analyzeFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        readingFile = true
        fileStatus = "Reading \(url.lastPathComponent)…"
        fileLines = []
        Task.detached(priority: .userInitiated) {
            let result: Result<FileFrameSource.Summary, Error>
            do {
                result = .success(try await FileFrameSource(url: url).readAll { _ in true })
            } catch {
                result = .failure(error)
            }
            await MainActor.run { self.showFile(url: url, result) }
        }
    }

    private func showFile(url: URL, _ result: Result<FileFrameSource.Summary, Error>) {
        readingFile = false
        switch result {
        case .failure(let error):
            fileStatus = "\(url.lastPathComponent): \(error.localizedDescription)"
        case .success(let s):
            fileStatus = url.lastPathComponent
            var lines = [
                "\(s.info.width)×\(s.info.height), codec \(s.info.codec), " + String(format: "%.2f s, nominal %.3f fps", s.info.durationSec, s.info.nominalFps),
                "Frames read: \(s.frames)" + (s.lumaPlaneOK ? "" : "  (WARNING: frames not in the expected luma format)"),
                String(format: "Decode speed on this Mac: %.0f frames/s", s.decodeFps),
            ]
            if let t = s.timing {
                lines += [
                    String(format: "Fps from timestamps: median %.3f, overall %.3f", t.medianFps, t.deliveredFps),
                    "Gaps: \(t.gapCount), about \(t.inferredDrops) frames missing; out-of-order timestamps: \(t.nonIncreasingCount)",
                    String(format: "Interval jitter: %.3f ms", t.intervalJitterSec * 1000),
                ]
            }
            fileLines = lines
        }
    }
}

struct SourceCheckView: View {
    @ObservedObject var cameras: CameraInventory
    @StateObject private var model = SourceCheckModel()
    @State private var selectedCamera = ""

    var body: some View {
        GroupBox("Frame source check") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("Camera", selection: $selectedCamera) {
                        ForEach(cameras.cameras) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 360)
                    Button(model.running ? "Stop" : "Start") {
                        model.running ? model.stopLive() : model.startLive(deviceID: selectedCamera)
                    }
                    .disabled(selectedCamera.isEmpty || cameras.status != .authorized)
                    Spacer()
                }
                Text(model.liveStatus).font(.callout).foregroundStyle(.secondary)
                ForEach(model.liveLines, id: \.self) { Text($0).font(.system(.body, design: .monospaced)) }

                Divider()

                HStack {
                    Button("Analyze video file…") { model.analyzeFile() }
                        .disabled(model.readingFile)
                    if model.readingFile { ProgressView().controlSize(.small) }
                    Spacer()
                }
                Text(model.fileStatus).font(.callout).foregroundStyle(.secondary)
                ForEach(model.fileLines, id: \.self) { Text($0).font(.system(.body, design: .monospaced)).textSelection(.enabled) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        .onAppear { if selectedCamera.isEmpty { selectedCamera = cameras.cameras.first?.id ?? "" } }
        .onChange(of: cameras.cameras.map(\.id)) { ids in
            if !ids.contains(selectedCamera) { selectedCamera = ids.first ?? "" }
        }
        .onDisappear { model.stopLive() }
    }
}
