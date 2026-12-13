import Foundation
import PuttCore

/// Lens calibrations live in ~/Library/Application Support/Putt In Work/, one JSON per camera
/// and resolution.
enum CalibrationStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Putt In Work", isDirectory: true)
    }

    static func url(cameraID: String, width: Int, height: Int) -> URL {
        directory.appendingPathComponent(LensCalibration.fileName(cameraID: cameraID, width: width, height: height))
    }

    @discardableResult
    static func save(_ cal: LensCalibration) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = url(cameraID: cal.cameraID, width: cal.intrinsics.width, height: cal.intrinsics.height)
        try cal.jsonData().write(to: url, options: .atomic)
        return url
    }

    static func load(cameraID: String, width: Int, height: Int) -> LensCalibration? {
        guard let data = try? Data(contentsOf: url(cameraID: cameraID, width: width, height: height)) else { return nil }
        return try? LensCalibration.decode(data)
    }

    /// Every saved calibration for a camera, any resolution.
    static func all(cameraID: String) -> [LensCalibration] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("lens-") }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? LensCalibration.decode($0) } }
            .filter { $0.cameraID == cameraID }
    }
}

/// Mat setups live next to the lens calibrations, one per camera and resolution.
extension CalibrationStore {
    static func matURL(cameraID: String, width: Int, height: Int) -> URL {
        directory.appendingPathComponent(MatCalibration.fileName(cameraID: cameraID, width: width, height: height))
    }

    @discardableResult
    static func saveMat(_ mat: MatCalibration) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = matURL(cameraID: mat.cameraID, width: mat.width, height: mat.height)
        try mat.jsonData().write(to: url, options: .atomic)
        return url
    }

    static func loadMat(cameraID: String, width: Int, height: Int) -> MatCalibration? {
        guard let data = try? Data(contentsOf: matURL(cameraID: cameraID, width: width, height: height)) else { return nil }
        return try? MatCalibration.decode(data)
    }

    static func allMats(cameraID: String) -> [MatCalibration] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("mat-") }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? MatCalibration.decode($0) } }
            .filter { $0.cameraID == cameraID }
    }
}
