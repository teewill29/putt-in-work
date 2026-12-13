import AVFoundation
import Combine
import PuttCore

struct CameraInfo: Identifiable {
    let id: String
    let name: String
    let model: String
    let best: CameraMode?
    let modes: [CameraMode]
}

/// Lists cameras macOS can see, their modes, and camera permission state.
@MainActor
final class CameraInventory: ObservableObject {
    @Published private(set) var status: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var cameras: [CameraInfo] = []

    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        for name in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var statusText: String {
        switch status {
        case .authorized: return "Allowed"
        case .denied: return "Denied. Turn it on in System Settings › Privacy & Security › Camera."
        case .restricted: return "Restricted by this Mac's settings"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }

    func refresh() {
        status = AVCaptureDevice.authorizationStatus(for: .video)
        cameras = Self.discover()
    }

    func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private static func discover() -> [CameraInfo] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types.append(.external)
        } else {
            types.append(.externalUnknown)
        }
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified)
        return session.devices.map { device in
            let modes = device.formats.map { format -> CameraMode in
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
                return CameraMode(width: Int(dims.width), height: Int(dims.height), maxFps: fps)
            }
            return CameraInfo(
                id: device.uniqueID,
                name: device.localizedName,
                model: device.modelID,
                best: CameraModeSelector.best(from: modes),
                modes: CameraModeSelector.summarize(modes)
            )
        }
    }
}
