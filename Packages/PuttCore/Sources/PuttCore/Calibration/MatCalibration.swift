import Foundation

public enum MatQuality: String, Codable, Sendable {
    case good, fair, poor

    public var usable: Bool { self != .poor }
}

/// The mat reference (TRACKING.md section 3): tape crosses whose layout comes from measured
/// distances, where they appear in the image, and the resulting map from undistorted image
/// points to the mat plane plus the camera pose.
///
/// Mat frame: origin at cross A, x from A toward B (the putting direction), y to the left,
/// z up. Meters.
public struct MatCalibration: Codable, Equatable, Sendable {
    public static let labels = ["A", "B", "C", "D", "E"]
    public static let currentFormat = 1

    public var formatVersion: Int
    public var createdAt: Date
    /// Last time the crosses were found where expected (or the pose re-fitted).
    public var checkedAt: Date
    public var cameraID: String
    public var cameraName: String
    public var width: Int
    public var height: Int
    /// The lens calibration this was solved with.
    public var lensCreatedAt: Date
    public var layout: MarkerLayout
    /// Cross positions on the mat (layout in the mat frame), meters.
    public var crossesM: [Vec2]
    /// Cross centers in the image, pixels.
    public var crossesPx: [Vec2]
    /// Mat (meters) → undistorted normalized image coordinates.
    public var homography: Homography
    public var pose: PlanePose
    /// How far the crosses are from where the fitted mat puts them (pixels).
    public var reprojectionRmsPx: Double
    public var reprojectionWorstPx: Double
    /// What the reference points are. Nil (older files) = tape crosses.
    public var markerStyle: MarkerStyle?

    public var style: MarkerStyle { markerStyle ?? .tapeCrosses }

    /// Names of the reference points, in click order.
    public var markerLabels: [String] { style.labels(count: crossesPx.count) }

    public var cameraHeightM: Double { pose.cameraPosition.z }

    /// How far the solved camera height moved from an earlier setup of the same camera, as a
    /// fraction (0.3 = 30 %). The lens calibration fixes the focal length, so if the camera's
    /// picture zooms (Continuity Camera can come back cropped after reconnecting) the solved
    /// height jumps even though nothing moved, and every distance would be off. Small nudges of
    /// the arm stay well under 10 %.
    public func heightChange(from previous: MatCalibration) -> Double {
        let before = previous.cameraHeightM
        guard before > 0 else { return 0 }
        return abs(cameraHeightM - before) / before
    }

    /// A height change above this is treated as a zoomed or re-cropped picture, not a nudge.
    public static let zoomSuspectFraction = 0.15

    /// Angle between the camera's view direction and straight down.
    public var tiltRad: Double {
        let r = pose.rotation
        // Optical axis in mat coordinates is the third row of R.
        return acos(max(-1, min(1, -r[8])))
    }

    public var quality: MatQuality {
        if reprojectionRmsPx < 0.6 && reprojectionWorstPx < 1.2 { return .good }
        if reprojectionRmsPx < 1.5 && reprojectionWorstPx < 3 { return .fair }
        return .poor
    }

    /// Image point (pixels) → point on the mat plane at `heightM` (meters), via the pose.
    public func matPoint(fromPixel px: Vec2, lens: LensIntrinsics, heightM: Double = 0) -> Vec2? {
        guard let n = lens.normalized(fromPixel: px) else { return nil }
        if heightM == 0, let inv = homography.inverse { return inv.apply(n) }
        return pose.intersect(normalized: n, heightM: heightM)
    }

    /// Solves the mat from a consistent layout and where each cross appears.
    public static func solve(layout: MarkerLayout, crossesPx: [Vec2], lens: LensIntrinsics,
                             lensCreatedAt: Date, cameraID: String, cameraName: String,
                             createdAt: Date) -> Result<MatCalibration, PuttError> {
        guard crossesPx.count == layout.positions.count, crossesPx.count >= 4 else {
            return .failure(PuttError("Need every cross clicked."))
        }
        let normalized = crossesPx.compactMap { lens.normalized(fromPixel: $0) }
        guard normalized.count == crossesPx.count else { return .failure(PuttError("A cross is outside the lens model.")) }
        for mirror in [false, true] {
            let mat = (mirror ? layout.mirrored() : layout).positions
            guard let h = Homography.fit(from: mat, to: normalized), let pose = PlanePose(matToNormalized: h) else {
                return .failure(PuttError("The crosses can't be fitted: are three of them in a line?"))
            }
            guard pose.cameraPosition.z > 0 else { continue }
            var errs: [Double] = []
            for (m, px) in zip(mat, crossesPx) {
                guard let q = h.apply(m) else { return .failure(PuttError("Couldn't fit the mat.")) }
                errs.append((lens.pixel(fromNormalized: q) - px).length)
            }
            let rms = (errs.reduce(0) { $0 + $1 * $1 } / Double(errs.count)).squareRoot()
            let cal = MatCalibration(formatVersion: currentFormat, createdAt: createdAt, checkedAt: createdAt,
                                     cameraID: cameraID, cameraName: cameraName, width: lens.width, height: lens.height,
                                     lensCreatedAt: lensCreatedAt, layout: layout, crossesM: mat, crossesPx: crossesPx,
                                     homography: h, pose: pose, reprojectionRmsPx: rms,
                                     reprojectionWorstPx: errs.max() ?? 0, markerStyle: nil)
            return .success(cal)
        }
        return .failure(PuttError("The fitted camera is below the mat: the crosses were clicked out of order."))
    }

    /// Same layout, crosses found at new image positions (the camera moved a little).
    public func refitted(crossesPx new: [Vec2], lens: LensIntrinsics, at date: Date) -> Result<MatCalibration, PuttError> {
        MatCalibration.solve(layout: layout, crossesPx: new, lens: lens, lensCreatedAt: lensCreatedAt,
                             cameraID: cameraID, cameraName: cameraName, createdAt: createdAt).map {
            var c = $0
            c.checkedAt = date
            c.markerStyle = markerStyle
            return c
        }
    }

    public static func fileName(cameraID: String, width: Int, height: Int) -> String {
        let safe = cameraID.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return "mat-\(String(safe))-\(width)x\(height).json"
    }

    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> MatCalibration {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(MatCalibration.self, from: data)
    }
}

/// The kind of reference marks on the mat.
public enum MarkerStyle: String, Codable, Sendable, CaseIterable {
    /// 5 tape crosses, A–E, with the 10 distances between them measured.
    case tapeCrosses
    /// A putting mat's two printed lines crossed by its printed foot marks; the line spacing
    /// and the marks' distances from the first one measured (`MarkerLayout.printedMat`).
    case printedMat

    public var finderConfig: TapeCrossFinder.Config {
        self == .printedMat ? .printedMat : TapeCrossFinder.Config()
    }

    /// Click order. Printed mat: the line nearer the top of the picture first, each line's
    /// marks from the one nearest the ball.
    public func labels(count: Int) -> [String] {
        switch self {
        case .tapeCrosses:
            return Array(MatCalibration.labels.prefix(count))
        case .printedMat:
            let perLine = count / 2
            return (0..<count).map { i in "\(i < perLine ? "top" : "bottom") line, mark \(i % perLine + 1)" }
        }
    }

    /// Short labels for drawing on the picture.
    public func shortLabels(count: Int) -> [String] {
        switch self {
        case .tapeCrosses: return labels(count: count)
        case .printedMat:
            let perLine = count / 2
            return (0..<count).map { i in "\(i < perLine ? "T" : "B")\(i % perLine + 1)" }
        }
    }
}

/// Start-of-session check: are the crosses still where the saved mat says?
public enum MatCheck {
    public enum Outcome: Equatable, Sendable {
        /// Every cross within `stillPx` of where it was.
        case unchanged(maxShiftPx: Double)
        /// The camera moved but the crosses still fit the measured layout: re-fitted.
        case cameraMoved(maxShiftPx: Double, updated: MatCalibration)
        /// The crosses no longer fit the measured layout (mat or tape moved): set up again.
        case crossesMoved(reprojectionRmsPx: Double)
        /// These crosses (indices) weren't found.
        case missing([Int])
    }

    public static let stillPx = 1.0

    public static func evaluate(_ saved: MatCalibration, foundPx: [Vec2?], lens: LensIntrinsics, at date: Date) -> Outcome {
        let missing = foundPx.indices.filter { foundPx[$0] == nil }
        guard missing.isEmpty, foundPx.count == saved.crossesPx.count else { return .missing(missing) }
        let found = foundPx.map { $0! }
        let shift = zip(found, saved.crossesPx).map { ($0 - $1).length }.max() ?? 0
        if shift <= stillPx { return .unchanged(maxShiftPx: shift) }
        switch saved.refitted(crossesPx: found, lens: lens, at: date) {
        case .success(let c) where c.quality.usable:
            return .cameraMoved(maxShiftPx: shift, updated: c)
        case .success(let c):
            return .crossesMoved(reprojectionRmsPx: c.reprojectionRmsPx)
        case .failure:
            return .crossesMoved(reprojectionRmsPx: .infinity)
        }
    }
}
