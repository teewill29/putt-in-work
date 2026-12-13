#include "PIWVisionCore.hpp"

#include <opencv2/calib3d.hpp>
#include <opencv2/core.hpp>
#include <opencv2/core/version.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/objdetect/aruco_detector.hpp>

#include <cmath>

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

bool findChessboard(const uint8_t* luma, int width, int height, size_t bytesPerRow, int cols, int rows,
                    std::vector<float>& cornersXY, bool quick) {
    cornersXY.clear();
    if (luma == nullptr || width <= 0 || height <= 0 || cols < 2 || rows < 2 ||
        bytesPerRow < static_cast<size_t>(width))
        return false;
    const cv::Mat image(height, width, CV_8UC1, const_cast<uint8_t*>(luma), bytesPerRow);
    std::vector<cv::Point2f> corners;
    bool found = false;
    // Quick mode (live preview): half resolution, single pass, then full resolution if the board
    // is too small to find at half. Half-res pixel i covers full-res pixels 2i and 2i+1, so its
    // center maps to 2i + 0.5.
    bool half = quick && width >= 1000;
    try {
        if (half) {
            cv::Mat small;
            cv::resize(image, small, cv::Size(width / 2, height / 2), 0, 0, cv::INTER_AREA);
            found = cv::findChessboardCornersSB(small, cv::Size(cols, rows), corners, cv::CALIB_CB_NORMALIZE_IMAGE);
        }
        if (half && !found) {
            // Small board (e.g. on a tablet): squares too few pixels at half resolution.
            half = false;
            found = cv::findChessboardCornersSB(image, cv::Size(cols, rows), corners, cv::CALIB_CB_NORMALIZE_IMAGE);
        } else if (!half) {
            const int flags = quick ? cv::CALIB_CB_NORMALIZE_IMAGE
                                    : cv::CALIB_CB_NORMALIZE_IMAGE | cv::CALIB_CB_EXHAUSTIVE | cv::CALIB_CB_ACCURACY;
            found = cv::findChessboardCornersSB(image, cv::Size(cols, rows), corners, flags);
        }
    } catch (const cv::Exception&) {
        return false;
    }
    if (!found || corners.size() != static_cast<size_t>(cols * rows)) return false;
    cornersXY.reserve(corners.size() * 2);
    for (const auto& c : corners) {
        cornersXY.push_back(half ? 2.f * c.x + 0.5f : c.x);
        cornersXY.push_back(half ? 2.f * c.y + 0.5f : c.y);
    }
    return true;
}

LensCalibrationResult calibrateLens(const std::vector<std::vector<float>>& views, int cols, int rows,
                                    double squareSizeM, int width, int height, LensModel model) {
    LensCalibrationResult r;
    r.model = model;
    r.width = width;
    r.height = height;
    const size_t n = static_cast<size_t>(cols * rows);
    if (views.size() < 5) {
        r.error = "need at least 5 views";
        return r;
    }

    std::vector<cv::Point3f> board;
    for (int y = 0; y < rows; ++y)
        for (int x = 0; x < cols; ++x) board.emplace_back(float(x * squareSizeM), float(y * squareSizeM), 0.f);

    std::vector<std::vector<cv::Point2f>> imagePoints;
    for (const auto& v : views) {
        if (v.size() != n * 2) {
            r.error = "a view has the wrong number of corners";
            return r;
        }
        std::vector<cv::Point2f> pts;
        pts.reserve(n);
        for (size_t i = 0; i < n; ++i) pts.emplace_back(v[2 * i], v[2 * i + 1]);
        imagePoints.push_back(std::move(pts));
    }
    const cv::Size size(width, height);

    try {
        std::vector<cv::Mat> rvecs, tvecs;
        if (model == LensModel::standard) {
            std::vector<std::vector<cv::Point3f>> objectPoints(imagePoints.size(), board);
            cv::Mat K = cv::Mat::eye(3, 3, CV_64F), D = cv::Mat::zeros(5, 1, CV_64F);
            cv::Mat stdIntrinsics, stdExtrinsics, perViewErrors;
            const cv::TermCriteria term(cv::TermCriteria::COUNT + cv::TermCriteria::EPS, 200, 1e-12);
            // k3 (the r^6 term) is only observable when the image reaches far from the axis. For a
            // narrow lens it trades off against k2 and the pair overfits: a real 0.6 px iPhone fit
            // gave k2 = 0.89, k3 = -5.5, cancelling in the middle and 7 px wrong at the corners.
            // Fit without k3 first; free it only for a wide view (corner radius >= 0.6).
            r.rmsPx = cv::calibrateCamera(objectPoints, imagePoints, size, K, D, rvecs, tvecs, stdIntrinsics,
                                          stdExtrinsics, perViewErrors, cv::CALIB_FIX_K3, term);
            double cornerRadius = 0;
            for (double u : {0.0, double(width - 1)})
                for (double v : {0.0, double(height - 1)})
                    cornerRadius = std::max(cornerRadius, std::hypot((u - K.at<double>(0, 2)) / K.at<double>(0, 0),
                                                                     (v - K.at<double>(1, 2)) / K.at<double>(1, 1)));
            r.k3Fixed = cornerRadius < 0.6;
            if (!r.k3Fixed) {
                K = cv::Mat::eye(3, 3, CV_64F);
                D = cv::Mat::zeros(5, 1, CV_64F);
                r.rmsPx = cv::calibrateCamera(objectPoints, imagePoints, size, K, D, rvecs, tvecs, stdIntrinsics,
                                              stdExtrinsics, perViewErrors, 0, term);
            }
            for (int i = 0; i < 9; ++i) r.K[i] = K.at<double>(i / 3, i % 3);
            // Standard deviation of fx: how well the views pin the focal length down. Views that
            // all face the camera squarely leave it nearly free (focal length trades off against
            // distance), whatever the fit error says.
            if (stdIntrinsics.total() >= 1) r.focalStdPx = stdIntrinsics.at<double>(0);
            for (int i = 0; i < 5; ++i) r.D.push_back(D.at<double>(i));
            for (size_t v = 0; v < imagePoints.size(); ++v) {
                std::vector<cv::Point2f> proj;
                cv::projectPoints(board, rvecs[v], tvecs[v], K, D, proj);
                r.perViewRmsPx.push_back(std::sqrt(cv::norm(imagePoints[v], proj, cv::NORM_L2SQR) / double(n)));
            }
        } else {
            std::vector<std::vector<cv::Point3d>> objectPoints;
            std::vector<std::vector<cv::Point2d>> imagePointsD;
            for (const auto& pts : imagePoints) {
                std::vector<cv::Point3d> o;
                std::vector<cv::Point2d> p;
                for (size_t i = 0; i < n; ++i) {
                    o.emplace_back(board[i].x, board[i].y, 0.0);
                    p.emplace_back(pts[i].x, pts[i].y);
                }
                objectPoints.push_back(std::move(o));
                imagePointsD.push_back(std::move(p));
            }
            cv::Matx33d K;
            cv::Vec4d D;
            r.rmsPx = cv::fisheye::calibrate(objectPoints, imagePointsD, size, K, D, rvecs, tvecs,
                                             cv::fisheye::CALIB_RECOMPUTE_EXTRINSIC | cv::fisheye::CALIB_FIX_SKEW,
                                             cv::TermCriteria(cv::TermCriteria::COUNT + cv::TermCriteria::EPS, 200, 1e-12));
            for (int i = 0; i < 9; ++i) r.K[i] = K(i / 3, i % 3);
            for (int i = 0; i < 4; ++i) r.D.push_back(D[i]);
            for (size_t v = 0; v < imagePointsD.size(); ++v) {
                std::vector<cv::Point2d> proj;
                cv::fisheye::projectPoints(objectPoints[v], proj, rvecs[v], tvecs[v], K, D);
                double ss = 0;
                for (size_t i = 0; i < n; ++i) {
                    const double dx = proj[i].x - imagePointsD[v][i].x, dy = proj[i].y - imagePointsD[v][i].y;
                    ss += dx * dx + dy * dy;
                }
                r.perViewRmsPx.push_back(std::sqrt(ss / double(n)));
            }
        }
    } catch (const cv::Exception& e) {
        r.error = e.what();
        return r;
    }
    r.ok = true;
    return r;
}

}  // namespace piw
