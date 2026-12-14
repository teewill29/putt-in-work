import AppKit
import SwiftUI

/// Control window. Phase 0 hello world: build info, camera permission, cameras, displays.
struct ControlView: View {
    @StateObject private var cameras = CameraInventory()
    @State private var screens: [NSScreen] = NSScreen.screens
    @State private var vision = VisionSelfCheck.run()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Putt In Work")
                    .font(.system(size: 40, weight: .bold))
                Text(BuildInfo.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                GroupBox("Vision engine") {
                    HStack {
                        Image(systemName: vision.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(vision.passed ? .green : .red)
                        Text(vision.summary).textSelection(.enabled)
                        Spacer()
                    }
                    .padding(6)
                }

                GroupBox("Camera access") {
                    HStack {
                        Text(cameras.statusText)
                        Spacer()
                        if cameras.status == .notDetermined {
                            Button("Allow camera") { cameras.requestAccess() }
                        } else if cameras.status == .denied {
                            Button("Open Privacy Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("Cameras") {
                    VStack(alignment: .leading, spacing: 12) {
                        if cameras.cameras.isEmpty {
                            Text("No cameras found.").foregroundStyle(.secondary)
                        }
                        ForEach(cameras.cameras) { cam in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(cam.name).font(.headline)
                                Text("Model: \(cam.model)").font(.caption).foregroundStyle(.secondary)
                                Text("Will use: \(cam.best?.description ?? "none")")
                                Text("Modes: " + cam.modes.map(\.description).joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                SourceCheckView(cameras: cameras)

                LensCalibrationPanel(cameras: cameras)

                MatSetupPanel(cameras: cameras)

                PuttTestPanel(cameras: cameras)

                GroupBox("Displays") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(screens.enumerated()), id: \.offset) { index, screen in
                            let size = screen.frame.size
                            Text("\(index + 1). \(screen.localizedName): \(Int(size.width))×\(Int(size.height)) pt, scale \(String(format: "%.0f", screen.backingScaleFactor))×")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                HStack {
                    Spacer()
                    Button("Refresh") {
                        cameras.refresh()
                        screens = NSScreen.screens
                    }
                    .keyboardShortcut("r")
                }
            }
            .padding(24)
        }
        .onAppear {
            if cameras.status == .notDetermined { cameras.requestAccess() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
    }
}
