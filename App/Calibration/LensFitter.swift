import Foundation
import PuttBridge
import PuttCore

/// Fits a lens from checkerboard views (OpenCV via the bridge) and builds the saved record.
/// Used for new calibrations and to re-fit saved ones when the fitting rules improve.
enum LensFitter {
    static func fit(views input: [[Vec2]], width: Int, height: Int, board: CheckerboardSpec, fisheye: Bool,
                    cameraName: String, cameraID: String, createdAt: Date) -> Result<LensCalibration, PuttError> {
        func run(_ views: [[Vec2]]) -> PIWLensCalibration {
            PIWOpenCV.calibrateLens(withViews: views.map { $0.flatMap { [NSNumber(value: $0.x), NSNumber(value: $0.y)] } },
                                    cols: board.cols, rows: board.rows, squareSizeM: board.squareSizeM,
                                    width: width, height: height, fisheye: fisheye)
        }
        var views = input
        var r = run(views)
        guard r.ok else { return .failure(PuttError("Calibration failed: \(r.error)")) }
        // Drop the worst outlier and re-fit, one at a time (dropping one changes the others'
        // errors), up to 20 % of the views.
        let cap = Int(Double(input.count) * 0.2)
        var dropped = 0
        while dropped < cap {
            let rms = r.perViewRmsPx.map(\.doubleValue)
            let bad = CalibrationOutliers.indices(perViewRmsPx: rms, maxFraction: 1)
            guard let worst = bad.max(by: { rms[$0] < rms[$1] }) else { break }
            var fewer = views
            fewer.remove(at: worst)
            let refit = run(fewer)
            guard refit.ok else { break }
            views = fewer
            r = refit
            dropped += 1
        }
        guard let lens = LensIntrinsics(model: fisheye ? .fisheye : .standard, width: width, height: height,
                                        K: r.cameraMatrix.map(\.doubleValue), distortion: r.distortion.map(\.doubleValue)) else {
            return .failure(PuttError("Calibration returned an invalid lens."))
        }
        let grid = CalibrationViewCollector(width: width, height: height, board: board)
        var covered = Set<Int>()
        for v in views { for p in v { if let i = grid.cell(of: p) { covered.insert(i) } } }
        let coverage = Double(covered.count) / Double(grid.config.gridCols * grid.config.gridRows)
        var cal = LensCalibration(intrinsics: lens, rmsPx: r.rmsPx, perViewRmsPx: r.perViewRmsPx.map(\.doubleValue),
                                  board: board, coverage: coverage, cameraName: cameraName, cameraID: cameraID,
                                  createdAt: createdAt, viewsPx: views.map { $0.flatMap { [$0.x, $0.y] } },
                                  droppedViews: dropped)
        cal.focalStdPx = r.focalStdPx >= 0 ? r.focalStdPx : nil
        cal.k3Fixed = fisheye ? nil : r.k3Fixed
        cal.fitVersion = LensCalibration.currentFitVersion
        return .success(cal)
    }

    /// Re-fits a saved calibration from its stored views with the current rules. Views already
    /// dropped by the old rules stay dropped (they weren't stored).
    static func refit(_ old: LensCalibration) -> Result<LensCalibration, PuttError> {
        let n = old.board.cornerCount
        let views = old.viewsPx.compactMap { flat -> [Vec2]? in
            guard flat.count == 2 * n else { return nil }
            return stride(from: 0, to: flat.count, by: 2).map { Vec2(flat[$0], flat[$0 + 1]) }
        }
        let result = fit(views: views, width: old.intrinsics.width, height: old.intrinsics.height, board: old.board,
                         fisheye: old.intrinsics.model == .fisheye, cameraName: old.cameraName, cameraID: old.cameraID,
                         createdAt: old.createdAt)
        return result.map { new in
            var c = new
            c.droppedViews += old.droppedViews
            return c
        }
    }
}
