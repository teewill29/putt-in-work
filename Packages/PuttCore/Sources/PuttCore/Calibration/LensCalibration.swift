import Foundation

/// The checkerboard used for lens calibration. `cols` × `rows` = inner corners.
public struct CheckerboardSpec: Equatable, Codable, Sendable {
    public var cols: Int
    public var rows: Int
    public var squareSizeM: Double

    public init(cols: Int, rows: Int, squareSizeM: Double) {
        self.cols = cols
        self.rows = rows
        self.squareSizeM = squareSizeM
    }

    public var cornerCount: Int { cols * rows }

    /// 9×6 inner corners (10×7 squares). Square size depends on the screen it's shown on.
    public static func standard(squareSizeM: Double) -> CheckerboardSpec {
        CheckerboardSpec(cols: 9, rows: 6, squareSizeM: squareSizeM)
    }
}

/// How far to trust a calibration (TRACKING.md section 2: target < 0.5 px, warn above 1.0).
public enum CalibrationQuality: String, Codable, Sendable {
    case good, fair, poor

    public static let goodBelowPx = 0.5
    public static let fairBelowPx = 1.0

    public init(rmsPx: Double) {
        if rmsPx.isFinite && rmsPx < CalibrationQuality.goodBelowPx { self = .good }
        else if rmsPx.isFinite && rmsPx < CalibrationQuality.fairBelowPx { self = .fair }
        else { self = .poor }
    }

    /// A poor calibration is never used for measurement.
    public var usable: Bool { self != .poor }
}

/// A saved lens calibration: one camera, one resolution. Written as JSON.
public struct LensCalibration: Equatable, Codable, Sendable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var intrinsics: LensIntrinsics
    public var rmsPx: Double
    public var perViewRmsPx: [Double]
    public var board: CheckerboardSpec
    /// Fraction of the coverage grid the board's corners reached (edges matter most).
    public var coverage: Double
    public var cameraName: String
    public var cameraID: String
    public var createdAt: Date
    /// The corner views used, pixel x, y pairs, so a calibration can be re-run or debugged.
    public var viewsPx: [[Double]]
    /// Views dropped as outliers before the final fit.
    public var droppedViews: Int
    /// OpenCV's standard deviation of fx (standard model). Informational only: it does NOT
    /// catch a focal length left undetermined by untilted views; the collector's tilt
    /// requirement does.
    public var focalStdPx: Double?

    /// Version of the fitting rules that produced this. Calibrations from older rules are
    /// re-fitted from `viewsPx` (nil = 1, the first rules).
    public var fitVersion: Int?
    /// Standard model: k3 held at 0 because the view is too narrow to determine it.
    public var k3Fixed: Bool?

    /// 2: k3 fixed for narrow views; outliers dropped one at a time; no near-duplicate views.
    public static let currentFitVersion = 2

    public var needsRefit: Bool { (fitVersion ?? 1) < LensCalibration.currentFitVersion && !viewsPx.isEmpty }

    /// Fewer views than this is never trusted, whatever the fit error. (The collector asks for
    /// 15; up to 20 % may be dropped as outliers.)
    public static let minViews = 12

    public init(intrinsics: LensIntrinsics, rmsPx: Double, perViewRmsPx: [Double], board: CheckerboardSpec,
                coverage: Double, cameraName: String, cameraID: String, createdAt: Date, viewsPx: [[Double]],
                droppedViews: Int) {
        formatVersion = LensCalibration.currentFormatVersion
        self.intrinsics = intrinsics
        self.rmsPx = rmsPx
        self.perViewRmsPx = perViewRmsPx
        self.board = board
        self.coverage = coverage
        self.cameraName = cameraName
        self.cameraID = cameraID
        self.createdAt = createdAt
        self.viewsPx = viewsPx
        self.droppedViews = droppedViews
    }

    public var quality: CalibrationQuality { CalibrationQuality(rmsPx: rmsPx) }

    /// Good enough to measure with. A calibration saved before the view, coverage and tilt
    /// requirements existed (e.g. 5 views) fails this and must be redone.
    public var isUsable: Bool { quality.usable && viewCount >= LensCalibration.minViews }
    public var viewCount: Int { viewsPx.count }

    /// A calibration only applies to the camera and resolution it was made with.
    public func applies(toCameraID id: String, width: Int, height: Int) -> Bool {
        id == cameraID && width == intrinsics.width && height == intrinsics.height
    }

    /// File name for a camera + resolution, safe on any file system.
    public static func fileName(cameraID: String, width: Int, height: Int) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        var safe = String(cameraID.map { allowed.contains($0) ? $0 : "_" }.prefix(80))
        if safe.isEmpty { safe = "camera" }
        return "lens-\(safe)-\(width)x\(height).json"
    }

    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> LensCalibration {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let c = try d.decode(LensCalibration.self, from: data)
        guard c.formatVersion <= currentFormatVersion else {
            throw PuttError("calibration file is from a newer app version (format \(c.formatVersion))")
        }
        return c
    }
}

/// Picks views to drop before refitting: per-view RMS far above the rest (a blurred, moving or
/// glare-damaged view). Never drops more than `maxFraction` of the views.
public enum CalibrationOutliers {
    public static func indices(perViewRmsPx: [Double], factor: Double = 3, floorPx: Double = 0.5,
                               maxFraction: Double = 0.2) -> [Int] {
        guard perViewRmsPx.count >= 5 else { return [] }
        let sorted = perViewRmsPx.sorted()
        let median = sorted[sorted.count / 2]
        let limit = max(factor * median, floorPx)
        let bad = perViewRmsPx.indices.filter { !(perViewRmsPx[$0] <= limit) }
            .sorted { perViewRmsPx[$0] > perViewRmsPx[$1] || perViewRmsPx[$1].isNaN }
        let cap = Int((Double(perViewRmsPx.count) * maxFraction).rounded(.down))
        return Array(bad.prefix(cap)).sorted()
    }
}

/// Simple error with a message (Foundation-only, works on Linux).
public struct PuttError: Error, CustomStringConvertible, LocalizedError {
    public let description: String
    public init(_ message: String) { description = message }
    public var errorDescription: String? { description }
}
