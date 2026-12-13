// Plain C++ over OpenCV. No Objective-C, no Apple headers, so it builds and tests on Linux too.
// The Objective-C++ wrapper (ObjC/PIWOpenCV.mm) is the only thing Swift sees.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace piw {

/// OpenCV version string, e.g. "4.11.0".
std::string opencvVersion();

/// One detected ArUco marker. Corners in pixel coordinates (pixel (0,0) center = 0,0),
/// clockwise from the marker's top-left as printed: TL, TR, BR, BL.
struct MarkerDetection {
    int id = -1;
    double corners[8] = {0, 0, 0, 0, 0, 0, 0, 0};  // x0, y0, x1, y1, x2, y2, x3, y3
};

/// Detects 4x4 ArUco markers (DICT_4X4_50) in an 8-bit luma image, with sub-pixel corner
/// refinement. `bytesPerRow` may exceed `width` (padded rows, as in CVPixelBuffer planes).
std::vector<MarkerDetection> detectArucoMarkers(const uint8_t* luma, int width, int height, size_t bytesPerRow);

/// Renders marker `id` (DICT_4X4_50) as a `sidePx`×`sidePx` 8-bit image, black on white,
/// including its 1-cell black border. Used for the print sheet and for tests.
std::vector<uint8_t> renderArucoMarker(int id, int sidePx);

/// Finds the inner corners of a checkerboard (`cols` × `rows` inner corners) with OpenCV's
/// sector-based detector (sub-pixel accurate). Corners are row-major from the board's first
/// corner, as x, y pairs. The detector may number from either end of the board.
/// Returns false if the full board isn't found. `quick` = live-preview mode (half resolution for
/// wide images, one pass): fast but coarse, never used for the calibration itself.
bool findChessboard(const uint8_t* luma, int width, int height, size_t bytesPerRow, int cols, int rows,
                    std::vector<float>& cornersXY, bool quick = false);

enum class LensModel { standard = 0, fisheye = 1 };

/// Result of a lens calibration. K row-major 3×3. D: standard = k1 k2 p1 p2 k3, fisheye = k1..k4.
struct LensCalibrationResult {
    bool ok = false;
    std::string error;
    LensModel model = LensModel::standard;
    int width = 0;
    int height = 0;
    double K[9] = {0};
    std::vector<double> D;
    double rmsPx = 0;
    std::vector<double> perViewRmsPx;
    /// Standard deviation of fx in pixels (standard model only; -1 = not computed).
    double focalStdPx = -1;
    /// Standard model: k3 held at 0 because the view is too narrow to determine it.
    bool k3Fixed = false;
};

/// Calibrates from detected views. Each view: cols*rows corners (x, y pairs) as returned by
/// findChessboard. `squareSizeM` = printed square size in meters.
LensCalibrationResult calibrateLens(const std::vector<std::vector<float>>& views, int cols, int rows,
                                    double squareSizeM, int width, int height, LensModel model);

}  // namespace piw
