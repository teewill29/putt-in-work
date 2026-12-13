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

}  // namespace piw
