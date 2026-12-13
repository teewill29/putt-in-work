import AppKit
import PuttCore
import SwiftUI

@MainActor
final class LensCalibrationPanelModel: ObservableObject {
    @Published var running = false
    @Published var message = ""
    @Published var saved: [LensCalibration] = []
    private var controller: CalibrationController?

    func refresh(cameraID: String) {
        saved = CalibrationStore.all(cameraID: cameraID).sorted { $0.createdAt > $1.createdAt }
    }

    func start(cameraID: String, fisheye: Bool) {
        guard controller == nil else { return }
        controller = CalibrationController.start(cameraID: cameraID, fisheye: fisheye) { [weak self] in
            guard let self else { return }
            if case .done(let summary, _, let file) = self.controller?.session.phase {
                self.message = "Saved \(file)\n\(summary)"
            } else if case .failed(let why) = self.controller?.session.phase {
                self.message = why
            } else {
                self.message = "Cancelled."
            }
            self.controller = nil
            self.running = false
            self.refresh(cameraID: cameraID)
        }
        if controller == nil {
            message = "Couldn't open the camera or the Mac's screen."
        } else {
            running = true
            message = ""
        }
    }
}

/// Control-window section: start a live lens calibration and see saved ones.
struct LensCalibrationPanel: View {
    @ObservedObject var cameras: CameraInventory
    @StateObject private var model = LensCalibrationPanelModel()
    @State private var selectedCamera = ""
    @State private var fisheye = false

    var body: some View {
        GroupBox("Lens calibration") {
            VStack(alignment: .leading, spacing: 10) {
                Text("""
                The checkerboard fills this Mac's screen; the camera feed and progress go to the TV. \
                Turn screen brightness up and avoid glare. Hold the laptop flat under the camera, then \
                move and tilt it so the board reaches every edge and corner of the picture. Hold still \
                until you hear the click for each view. Return calibrates, Esc cancels.
                """)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Camera", selection: $selectedCamera) {
                        ForEach(cameras.cameras) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 360)
                    Toggle("Fisheye lens model", isOn: $fisheye)
                        .help("Only for very wide (action-camera) lenses. Leave off for the iPhone.")
                    Button("Start lens calibration") { model.start(cameraID: selectedCamera, fisheye: fisheye) }
                        .disabled(selectedCamera.isEmpty || cameras.status != .authorized || model.running)
                    Spacer()
                }
                if Displays.external == nil {
                    Text("No TV connected: progress will only be shown in small text on the board screen.")
                        .font(.callout).foregroundStyle(.orange)
                }
                if !model.message.isEmpty {
                    Text(model.message).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                if model.saved.isEmpty {
                    Text("No saved calibration for this camera.").foregroundStyle(.secondary)
                }
                ForEach(model.saved, id: \.createdAt) { cal in
                    Text(String(format: "%d×%d: %.2f px (%@), %d views, coverage %.0f%%, %@",
                                cal.intrinsics.width, cal.intrinsics.height, cal.rmsPx, cal.quality.rawValue,
                                cal.viewCount, cal.coverage * 100,
                                cal.createdAt.formatted(date: .abbreviated, time: .shortened)))
                        .font(.system(.body, design: .monospaced))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        .onAppear {
            if selectedCamera.isEmpty { selectedCamera = cameras.cameras.first?.id ?? "" }
            model.refresh(cameraID: selectedCamera)
        }
        .onChange(of: cameras.cameras.map(\.id)) { ids in
            if !ids.contains(selectedCamera) { selectedCamera = ids.first ?? "" }
        }
        .onChange(of: selectedCamera) { model.refresh(cameraID: $0) }
    }
}
