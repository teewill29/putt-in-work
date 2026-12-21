import Foundation

/// A putt saved for debugging (CLAUDE.md rule 7): the tracked points with their timestamps,
/// the calibration they were measured with and the result. The owner sends these back so
/// real shots can be re-fitted and checked on Linux.
public struct ShotBundle: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    public var formatVersion: Int
    public var createdAt: Date
    public var appBuild: String
    public var cameraName: String
    /// e.g. "1920×1080 @ 60 fps".
    public var cameraMode: String
    /// Frame delivery around the shot.
    public var deliveredFps: Double?
    public var droppedFrames: Int?
    public var lens: LensIntrinsics
    public var mat: MatCalibration
    public var roi: PixelBox
    public var ballRadiusPx: Double
    public var report: ShotReport
    /// Where the ball really stopped, measured with a tape by the golfer: address center to rest
    /// center along the mat (meters). Nil when not measured. Used to fit the mat's speed.
    public var measuredRestDistanceM: Double?
    /// The golfer took this putt back (Cmd+M): the camera misread it. Kept so it can be diagnosed.
    public var mulligan: Bool?
    /// The putter that hit it (build 82) and the launch profile the fit used for it.
    public var putterName: String?
    public var launchProfile: LaunchProfile?

    public init(createdAt: Date, appBuild: String, cameraName: String, cameraMode: String, deliveredFps: Double?,
                droppedFrames: Int?, lens: LensIntrinsics, mat: MatCalibration, roi: PixelBox, ballRadiusPx: Double,
                report: ShotReport) {
        formatVersion = Self.currentFormat
        self.createdAt = createdAt
        self.appBuild = appBuild
        self.cameraName = cameraName
        self.cameraMode = cameraMode
        self.deliveredFps = deliveredFps
        self.droppedFrames = droppedFrames
        self.lens = lens
        self.mat = mat
        self.roi = roi
        self.ballRadiusPx = ballRadiusPx
        self.report = report
    }

    /// Fits the saved points again (with today's code).
    public func refit(profile: LaunchProfile? = nil) -> Result<ShotMeasurement, PuttError> {
        // As the tracker does: only points within the calibrated stretch of mat.
        let lastMark = mat.crossesM.map(\.x).max() ?? .infinity
        let clear = BallTracker.clearOfEdges(report.points, roi: roi, ballRadiusPx: ballRadiusPx)
        let pts = (clear.count >= ShotFit.minPoints ? clear : report.points)
            .filter { $0.mat.x <= lastMark + BallTracker.Config().fitBeyondMarksM }
        return ShotFit.fit(points: pts.count >= ShotFit.minPoints ? pts : report.points, address: report.address?.mat,
                           profile: profile ?? launchProfile ?? .standard)
    }

    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> ShotBundle {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(ShotBundle.self, from: data)
    }
}
