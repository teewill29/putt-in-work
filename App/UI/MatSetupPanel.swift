import AVFoundation
import PuttCore
import SwiftUI

@MainActor
final class MatSetupPanelModel: ObservableObject {
    static let pairs: [(Int, Int)] = [(0, 1), (0, 2), (0, 3), (0, 4), (1, 2), (1, 3), (1, 4), (2, 3), (2, 4), (3, 4)]
    private static let key = "mat.distanceTexts"

    @Published var texts: [String] {
        didSet { UserDefaults.standard.set(texts, forKey: Self.key) }
    }
    @Published var running = false
    @Published var message = ""
    @Published var saved: MatCalibration?
    private var controller: MatSetupController?
    private var checkSource: LiveFrameSource?
    private var checkGrabber: MatFrameGrabber?

    init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        texts = stored.count == Self.pairs.count ? stored : Array(repeating: "", count: Self.pairs.count)
    }

    static func pairName(_ k: Int) -> String {
        "\(MatCalibration.labels[pairs[k].0])–\(MatCalibration.labels[pairs[k].1])"
    }

    var parsed: [Double?] { texts.map { MeasuredLength.meters(from: $0) } }

    var layout: Result<MarkerLayout, PuttError>? {
        let p = parsed
        guard p.allSatisfy({ $0 != nil }) else { return nil }
        let d = Self.pairs.enumerated().map { k, pair in MeasuredDistance(a: pair.0, b: pair.1, meters: p[k]!) }
        return MarkerLayoutSolver.solve(markerCount: MatCalibration.labels.count, distances: d)
    }

    var layoutText: (String, Bool) {
        guard let layout else {
            let missing = parsed.filter { $0 == nil }.count
            return ("\(missing) distance(s) still to enter. Inches: 38 1/16, 38-1/16 or 38.0625.", false)
        }
        switch layout {
        case .failure(let e):
            return (e.description, false)
        case .success(let l) where l.isConsistent:
            return (String(format: "The 10 distances agree (largest mismatch %.2f in).", Units.inches(fromMeters: l.worstM)), true)
        case .success(let l):
            if let k = l.suspect, let e = l.suspectErrorM {
                return ("\(Self.pairName(k)) doesn't fit the others: it reads \(MeasuredLength.inchesText(meters: abs(e))) "
                        + (e > 0 ? "long" : "short") + ". Re-measure \(Self.pairName(k)) (and check you typed it right).", false)
            }
            return ("The distances don't agree with each other. Re-measure them.", false)
        }
    }

    func refresh(cameraID: String) {
        saved = CalibrationStore.allMats(cameraID: cameraID).max { $0.checkedAt < $1.checkedAt }
    }

    func start(cameraID: String) {
        guard controller == nil, !running, case .success(let l)? = layout, l.isConsistent else { return }
        controller = MatSetupController.start(cameraID: cameraID, layout: l) { [weak self] in
            guard let self else { return }
            if case .saved(let path)? = self.controller?.session.phase, let m = self.controller?.session.result {
                self.message = "Saved \(path)\n" + MatSetupSession.summary(m)
            } else {
                self.message = "Mat setup closed without saving."
            }
            self.controller = nil
            self.running = false
            self.refresh(cameraID: cameraID)
        }
        if controller == nil {
            message = "Couldn't open the camera."
        } else {
            running = true
            message = ""
        }
    }

    /// The camera picture with the suggested cross positions, before any distances exist.
    func showCamera(cameraID: String) {
        guard controller == nil, !running else { return }
        controller = MatSetupController.start(cameraID: cameraID, layout: nil) { [weak self] in
            self?.controller = nil
            self?.running = false
        }
        if controller == nil { message = "Couldn't open the camera." } else { running = true; message = "" }
    }

    /// Start-of-session check: finds the crosses where the saved mat says and re-fits the pose
    /// if the camera moved a little.
    func check(cameraID: String) {
        guard !running, let device = AVCaptureDevice(uniqueID: cameraID) else { return }
        let src = LiveFrameSource(device: device)
        let grabber = MatFrameGrabber()
        src.discardsLateFrames = true
        src.onFrame = { grabber.frameArrived($0) }
        do { try src.start() } catch {
            message = error.localizedDescription
            return
        }
        guard let mode = src.mode else {
            src.stop()
            return
        }
        guard let mat = CalibrationStore.loadMat(cameraID: cameraID, width: mode.width, height: mode.height),
              let lens = CalibrationStore.load(cameraID: cameraID, width: mode.width, height: mode.height) else {
            src.stop()
            message = "No saved mat (or lens calibration) for this camera at \(mode.width)×\(mode.height)."
            return
        }
        running = true
        message = "Checking the crosses…"
        checkSource = src
        checkGrabber = grabber
        // Let exposure settle, then measure.
        grabber.afterFrames(45) {
            grabber.measureCrosses(near: mat.crossesPx, lens: lens.intrinsics, frames: 6) { results in
                let found: [Vec2?] = results.map { if case .success(let m) = $0 { return m.center } else { return nil } }
                let outcome = MatCheck.evaluate(mat, foundPx: found, lens: lens.intrinsics, at: Date())
                Task { @MainActor [weak self] in self?.finishCheck(outcome, mat: mat, cameraID: cameraID) }
            }
        }
    }

    private func finishCheck(_ outcome: MatCheck.Outcome, mat: MatCalibration, cameraID: String) {
        checkSource?.stop()
        checkSource = nil
        checkGrabber = nil
        running = false
        switch outcome {
        case .unchanged(let shift):
            var m = mat
            m.checkedAt = Date()
            try? CalibrationStore.saveMat(m)
            message = String(format: "Nothing moved (crosses within %.2f px). Ready.", shift)
        case .cameraMoved(let shift, let updated):
            do {
                try CalibrationStore.saveMat(updated)
                message = String(format: "The camera moved %.1f px. Re-fitted from the crosses and saved (fit %.2f px). Ready.\n",
                                 shift, updated.reprojectionRmsPx) + MatSetupSession.summary(updated)
            } catch {
                message = "Couldn't save: \(error.localizedDescription)"
            }
        case .crossesMoved(let rms):
            message = String(format: "The crosses moved relative to each other (fit %.1f px): the blanket or tape shifted. "
                             + "Re-measure the distances and set the mat up again.", rms)
        case .missing(let idx):
            message = "Couldn't find cross " + idx.map { MatCalibration.labels[$0] }.joined(separator: ", ")
                + ". Is something covering it, or did the camera move a lot? Set the mat up again if it moved."
        }
        refresh(cameraID: cameraID)
    }
}

/// Control-window section: type the tape-measured distances, then click the crosses.
struct MatSetupPanel: View {
    @ObservedObject var cameras: CameraInventory
    @StateObject private var model = MatSetupPanelModel()
    @State private var selectedCamera = ""

    var body: some View {
        GroupBox("Mat setup (tape crosses)") {
            VStack(alignment: .leading, spacing: 10) {
                Text("""
                Do this once after the camera, blanket and crosses are in place (see calibration/tape-cross-setup.png). \
                "Show camera" shows the picture for placing them. \
                Type the 10 center-to-center distances, then click each cross in the camera picture: A, B, C, D, E. \
                A → B is the putting direction. Each session, "Check mat" confirms nothing moved.
                """)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    ForEach(0..<5, id: \.self) { row in
                        GridRow {
                            pairLabel(row)
                            input(row)
                            parsedText(row)
                            pairLabel(row + 5)
                            input(row + 5)
                            parsedText(row + 5)
                        }
                    }
                }
                let status = model.layoutText
                let ok = status.1
                Text(status.0)
                    .foregroundColor(ok ? .green : (model.layout == nil ? .secondary : .red))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Camera", selection: $selectedCamera) {
                        ForEach(cameras.cameras) { Text($0.name).tag($0.id) }
                    }
                    .frame(maxWidth: 360)
                    Button("Show camera") { model.showCamera(cameraID: selectedCamera) }
                        .disabled(selectedCamera.isEmpty || cameras.status != .authorized || model.running)
                    Button("Click the crosses…") { model.start(cameraID: selectedCamera) }
                        .disabled(!ok || selectedCamera.isEmpty || cameras.status != .authorized || model.running)
                    Button("Check mat") { model.check(cameraID: selectedCamera) }
                        .disabled(model.saved == nil || selectedCamera.isEmpty || cameras.status != .authorized || model.running)
                    Spacer()
                }
                if let m = model.saved {
                    Text("Saved mat (\(m.width)×\(m.height)), checked \(m.checkedAt.formatted(date: .abbreviated, time: .shortened)): "
                         + MatSetupSession.summary(m))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No mat set up for this camera yet.").foregroundStyle(.secondary)
                }
                if !model.message.isEmpty {
                    Text(model.message).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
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

    private func pairLabel(_ k: Int) -> some View {
        Text(MatSetupPanelModel.pairName(k)).font(.system(.body, design: .monospaced).bold())
    }

    private func input(_ k: Int) -> some View {
        TextField("inches", text: $model.texts[k]).frame(width: 120)
    }

    private func parsedText(_ k: Int) -> some View {
        let m = model.parsed[k]
        let text = m.map { MeasuredLength.inchesText(meters: $0) } ?? (model.texts[k].isEmpty ? "" : "?")
        return Text(text)
            .foregroundColor(m == nil ? .red : .secondary)
            .frame(width: 110, alignment: .leading)
    }
}
