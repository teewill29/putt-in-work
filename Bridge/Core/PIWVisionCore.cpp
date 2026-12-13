#include "PIWVisionCore.hpp"

#include <opencv2/core.hpp>
#include <opencv2/core/version.hpp>
#include <opencv2/objdetect/aruco_detector.hpp>

namespace piw {

std::string opencvVersion() { return CV_VERSION; }

static const cv::aruco::Dictionary& dictionary() {
    static const cv::aruco::Dictionary dict = cv::aruco::getPredefinedDictionary(cv::aruco::DICT_4X4_50);
    return dict;
}

std::vector<MarkerDetection> detectArucoMarkers(const uint8_t* luma, int width, int height, size_t bytesPerRow) {
    std::vector<MarkerDetection> out;
    if (luma == nullptr || width <= 0 || height <= 0 || bytesPerRow < static_cast<size_t>(width)) return out;

    // Wraps the caller's buffer; no copy.
    const cv::Mat image(height, width, CV_8UC1, const_cast<uint8_t*>(luma), bytesPerRow);

    cv::aruco::DetectorParameters params;
    params.cornerRefinementMethod = cv::aruco::CORNER_REFINE_SUBPIX;
    params.cornerRefinementWinSize = 5;
    params.cornerRefinementMaxIterations = 50;
    params.cornerRefinementMinAccuracy = 0.01;
    const cv::aruco::ArucoDetector detector(dictionary(), params);

    std::vector<std::vector<cv::Point2f>> corners;
    std::vector<int> ids;
    detector.detectMarkers(image, corners, ids);

    out.reserve(ids.size());
    for (size_t i = 0; i < ids.size(); ++i) {
        MarkerDetection m;
        m.id = ids[i];
        for (int k = 0; k < 4; ++k) {
            m.corners[2 * k] = corners[i][k].x;
            m.corners[2 * k + 1] = corners[i][k].y;
        }
        out.push_back(m);
    }
    return out;
}

std::vector<uint8_t> renderArucoMarker(int id, int sidePx) {
    if (id < 0 || id >= dictionary().bytesList.rows || sidePx < 6) return {};
    cv::Mat img;
    cv::aruco::generateImageMarker(dictionary(), id, sidePx, img, 1);
    return std::vector<uint8_t>(img.datastart, img.dataend);
}

}  // namespace piw
