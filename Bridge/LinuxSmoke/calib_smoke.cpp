// Linux check of checkerboard detection + lens calibration: render views of a 9x6 board
// through a known lens, then require detection and calibration to recover that lens.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include <opencv2/calib3d.hpp>
#include <opencv2/core.hpp>

#include "PIWVisionCore.hpp"

#define CHECK(cond) do { if (!(cond)) { std::fprintf(stderr, "FAIL %s:%d %s\n", __FILE__, __LINE__, #cond); std::exit(1); } } while (0)

static const int kCols = 9, kRows = 6;
static const double kSq = 0.025;

struct Lens {
    piw::LensModel model;
    cv::Matx33d K;
    std::vector<double> D;
};

static void undistort(const Lens& L, const std::vector<cv::Point2d>& px, std::vector<cv::Point2d>& out) {
    if (L.model == piw::LensModel::standard) cv::undistortPoints(px, out, L.K, L.D);
    else cv::fisheye::undistortPoints(px, out, L.K, cv::Vec4d(L.D[0], L.D[1], L.D[2], L.D[3]));
}

static void project(const Lens& L, const std::vector<cv::Point3d>& pts, const cv::Vec3d& rvec, const cv::Vec3d& tvec,
                    std::vector<cv::Point2d>& out) {
    if (L.model == piw::LensModel::standard) cv::projectPoints(pts, rvec, tvec, L.K, L.D, out);
    else cv::fisheye::projectPoints(pts, out, rvec, tvec, L.K, cv::Vec4d(L.D[0], L.D[1], L.D[2], L.D[3]));
}

// Renders the board (with a white paper margin) on a gray background, 3x3 supersampled.
static cv::Mat render(const Lens& L, const cv::Vec3d& rvec, const cv::Vec3d& tvec, int w, int h) {
    cv::Matx33d R;
    cv::Rodrigues(rvec, R);
    const cv::Matx33d H(R(0, 0), R(0, 1), tvec[0], R(1, 0), R(1, 1), tvec[1], R(2, 0), R(2, 1), tvec[2]);
    const cv::Matx33d Hi = H.inv();
    std::vector<cv::Point2d> px;
    const int ss = 3, ns = ss * ss;
    px.reserve(size_t(w) * h * ns);
    for (int v = 0; v < h; ++v)
        for (int u = 0; u < w; ++u)
            for (int s = 0; s < ns; ++s) px.emplace_back(u + ((s % ss) + 0.5) / ss - 0.5, v + ((s / ss) + 0.5) / ss - 0.5);
    std::vector<cv::Point2d> n;
    undistort(L, px, n);
    cv::Mat img(h, w, CV_8UC1);
    for (int i = 0; i < w * h; ++i) {
        double sum = 0;
        for (int s = 0; s < ns; ++s) {
            const cv::Point2d& q = n[size_t(i) * ns + s];
            const cv::Vec3d b = Hi * cv::Vec3d(q.x, q.y, 1.0);
            const double X = b[0] / b[2], Y = b[1] / b[2];
            double lum = 110;  // background
            if (b[2] > 0 && X > -2 * kSq && X < (kCols + 1) * kSq && Y > -2 * kSq && Y < (kRows + 1) * kSq) {
                lum = 235;  // paper
                if (X > -kSq && X < kCols * kSq && Y > -kSq && Y < kRows * kSq) {
                    const int ix = int(std::floor(X / kSq)) + 1, iy = int(std::floor(Y / kSq)) + 1;
                    lum = ((ix + iy) % 2 == 0) ? 25 : 235;
                }
            }
            sum += lum;
        }
        img.data[i] = cv::saturate_cast<uint8_t>(sum / ns);
    }
    return img;
}

// maxCornerPx: the detector assumes locally straight edges, so strong fisheye curvature costs
// a few tenths of a pixel on the worst corner; the calibration checks below are what matter.
// maxBendPx: lens error left after the marker homography, across the area the board covered.
static void runCase(const char* name, const Lens& truth, int w, int h, double distance, double maxCornerPx,
                    double maxBendPx) {
    std::vector<cv::Point3d> board, outline = {{-kSq, -kSq, 0}, {kCols * kSq, -kSq, 0}, {kCols * kSq, kRows * kSq, 0}, {-kSq, kRows * kSq, 0}};
    for (int y = 0; y < kRows; ++y)
        for (int x = 0; x < kCols; ++x) board.emplace_back(x * kSq, y * kSq, 0);
    const cv::Vec3d center((kCols - 1) * kSq / 2, (kRows - 1) * kSq / 2, 0);

    std::vector<std::vector<float>> views;
    double worstCornerErr = 0, sumCornerErr = 0;
    size_t cornerCount = 0;
    int attempted = 0, quickFound = 0;
    double quickWorst = 0;
    // 45 views: aim board centers at a 5x3 grid at the frame edges, three tilt sets, and slide
    // each board inward until it fits, the way a person pushes the board into the corners.
    const double us[5] = {0.03, 0.27, 0.5, 0.73, 0.97}, vs[3] = {0.05, 0.5, 0.95};
    for (int k = 0; k < 45; ++k) {
        {
            const int gx = k % 5, gy = (k / 5) % 3, set = k / 15;
            const double sign = set == 1 ? -1.0 : 1.0, tilt = set == 2 ? 0.15 : 0.3;
            const cv::Vec3d rvec(sign * tilt * ((k % 3) - 1), sign * tilt * (((k + 1) % 3) - 1), 0.15 * ((k % 4) - 1.5));
            cv::Matx33d R;
            cv::Rodrigues(rvec, R);
            const double d = distance * (1.0 + 0.1 * ((k % 3) - 1));
            double u = us[gx] * w, v = vs[gy] * h;
            cv::Vec3d tvec;
            bool inside = false;
            for (int step = 0; step < 40 && !inside; ++step) {
                const cv::Vec3d c(d * (u - truth.K(0, 2)) / truth.K(0, 0), d * (v - truth.K(1, 2)) / truth.K(1, 1), d);
                tvec = c - R * center;
                std::vector<cv::Point2d> o;
                project(truth, outline, rvec, tvec, o);
                inside = true;
                for (auto& p : o) inside = inside && p.x > 2 && p.y > 2 && p.x < w - 3 && p.y < h - 3;
                u += (0.5 * w - u) * 0.05;
                v += (0.5 * h - v) * 0.05;
            }
            if (!inside) continue;
            ++attempted;
            const cv::Mat img = render(truth, rvec, tvec, w, h);
            std::vector<float> corners;
            if (!piw::findChessboard(img.data, w, h, size_t(w), kCols, kRows, corners)) continue;
            std::vector<float> rough;
            if (piw::findChessboard(img.data, w, h, size_t(w), kCols, kRows, rough, true)) {
                ++quickFound;
                const size_t n = rough.size() / 2;
                double f = 0, rv = 0;
                for (size_t i = 0; i < n; ++i) {
                    f = std::max(f, double(std::hypot(rough[2 * i] - corners[2 * i], rough[2 * i + 1] - corners[2 * i + 1])));
                    rv = std::max(rv, double(std::hypot(rough[2 * i] - corners[2 * (n - 1 - i)], rough[2 * i + 1] - corners[2 * (n - 1 - i) + 1])));
                }
                quickWorst = std::max(quickWorst, std::min(f, rv));
            }
            std::vector<cv::Point2d> expected;
            project(truth, board, rvec, tvec, expected);
            // The detector may number corners from either end of the board.
            double fwd = 0, rev = 0, fwdSum = 0, revSum = 0;
            const size_t m = expected.size();
            for (size_t i = 0; i < m; ++i) {
                const double ef = std::hypot(corners[2 * i] - expected[i].x, corners[2 * i + 1] - expected[i].y);
                const double er = std::hypot(corners[2 * i] - expected[m - 1 - i].x, corners[2 * i + 1] - expected[m - 1 - i].y);
                fwd = std::max(fwd, ef);
                rev = std::max(rev, er);
                fwdSum += ef;
                revSum += er;
            }
            worstCornerErr = std::max(worstCornerErr, std::min(fwd, rev));
            sumCornerErr += std::min(fwdSum, revSum);
            cornerCount += m;
            views.push_back(corners);
        }
    }
    const double meanCornerErr = sumCornerErr / double(cornerCount);
    std::printf("[%s] views rendered %d, detected %zu, corner error mean %.3f px, worst %.3f px\n", name, attempted,
                views.size(), meanCornerErr, worstCornerErr);
    std::printf("[%s] quick (preview) detector found %d, worst offset from accurate %.2f px\n", name, quickFound, quickWorst);
    CHECK(attempted >= 20);
    CHECK(quickFound * 10 >= int(views.size()) * 8);
    CHECK(quickWorst < 2.0);
    CHECK(views.size() * 10 >= size_t(attempted) * 9);  // edge views of a strong fisheye can fail
    // Steeply tilted, 2x2-antialiased renders: individual corners can be off by a few tenths.
    CHECK(meanCornerErr < 0.12);
    CHECK(worstCornerErr < maxCornerPx);

    // Same foreshortening cue as CalibrationViewCollector.tilt: these poses must meet the
    // app's tilt requirement (3 views per axis with |log edge ratio| >= 0.05).
    int tiltLR = 0, tiltTB = 0;
    for (const auto& v : views) {
        auto len = [&](int a, int b) { return std::hypot(v[2 * a] - v[2 * b], v[2 * a + 1] - v[2 * b + 1]); };
        const int n = kCols * kRows;
        if (std::fabs(std::log(len(n - kCols, 0) / len(n - 1, kCols - 1))) >= 0.05) ++tiltLR;
        if (std::fabs(std::log(len(kCols - 1, 0) / len(n - 1, n - kCols))) >= 0.05) ++tiltTB;
    }
    std::printf("[%s] tilted views: left-right %d, top-bottom %d\n", name, tiltLR, tiltTB);
    CHECK(tiltLR >= 3 && tiltTB >= 3);

    const auto r = piw::calibrateLens(views, kCols, kRows, kSq, w, h, truth.model);
    CHECK(r.ok);
    std::printf("[%s] rms %.4f px, fx %.2f (true %.2f) fy %.2f cx %.2f (true %.2f) cy %.2f (true %.2f)\n", name, r.rmsPx, r.K[0],
                truth.K(0, 0), r.K[4], r.K[2], truth.K(0, 2), r.K[5], truth.K(1, 2));
    CHECK(r.rmsPx < 0.2);
    std::printf("[%s] focal length std %.2f px (%.3f%%), k3 %s\n", name, r.focalStdPx, 100 * r.focalStdPx / r.K[0],
                r.k3Fixed ? "fixed" : "free");
    if (truth.model == piw::LensModel::standard) CHECK(r.focalStdPx > 0 && r.focalStdPx / r.K[0] < 0.003);
    CHECK(std::fabs(r.K[0] / truth.K(0, 0) - 1) < 0.005);
    CHECK(std::fabs(r.K[2] - truth.K(0, 2)) < 2.0 && std::fabs(r.K[5] - truth.K(1, 2)) < 2.0);
    CHECK(r.perViewRmsPx.size() == views.size());

    // What matters: the fitted lens maps pixels to rays like the true one, across the frame.
    // Coverage: the detected corners must span most of the frame.
    double minX = w, maxX = 0, minY = h, maxY = 0;
    for (const auto& v : views)
        for (size_t i = 0; i < v.size(); i += 2) {
            minX = std::min(minX, double(v[i])); maxX = std::max(maxX, double(v[i]));
            minY = std::min(minY, double(v[i + 1])); maxY = std::max(maxY, double(v[i + 1]));
        }
    std::printf("[%s] corner coverage x %.0f..%.0f of %d, y %.0f..%.0f of %d\n", name, minX, maxX, w, minY, maxY, h);
    CHECK((maxX - minX) > 0.85 * w && (maxY - minY) > 0.8 * h);

    Lens fitted{truth.model, cv::Matx33d(r.K), r.D};
    // Grade the lens only where the board was seen: grid points within 20 px of a detected corner.
    std::vector<cv::Point2d> grid, a, b;
    for (int y = 0; y < h; y += 8)
        for (int x = 0; x < w; x += 8) {
            bool near = false;
            for (const auto& vw : views) {
                for (size_t i = 0; i < vw.size() && !near; i += 2) near = std::hypot(vw[i] - x, vw[i + 1] - y) < 20;
                if (near) break;
            }
            if (near) grid.emplace_back(x, y);
        }
    std::printf("[%s] graded %zu grid points near seen corners\n", name, grid.size());
    undistort(truth, grid, a);
    undistort(fitted, grid, b);
    double worst = 0;
    for (size_t i = 0; i < grid.size(); ++i) worst = std::max(worst, std::hypot(a[i].x - b[i].x, a[i].y - b[i].y) * truth.K(0, 0));
    std::printf("[%s] raw ray difference near seen corners (incl. zoom/center offset): %.3f px\n", name, worst);
    // Not checked: a small focal/center offset dominates this number and the marker pose absorbs it.

    // What measurement depends on: after the per-session marker homography absorbs any
    // projective difference (focal length, center), the residual bending must be tiny.
    const cv::Mat Hfit = cv::findHomography(b, a, 0);
    CHECK(!Hfit.empty());
    double bend = 0;
    for (size_t i = 0; i < grid.size(); ++i) {
        const cv::Vec3d q = cv::Matx33d(Hfit) * cv::Vec3d(b[i].x, b[i].y, 1.0);
        bend = std::max(bend, std::hypot(q[0] / q[2] - a[i].x, q[1] / q[2] - a[i].y) * truth.K(0, 0));
    }
    std::printf("[%s] residual distortion error after homography: %.3f px\n", name, bend);
    CHECK(bend < maxBendPx);
}

int main() {
    const int w = 1280, h = 720;
    runCase("standard", {piw::LensModel::standard, cv::Matx33d(950, 0, 645.5, 0, 950, 358.2, 0, 0, 1), {-0.12, 0.09, 0.0008, -0.0005, -0.02}}, w, h, 0.75, 0.5, 0.3);
    // Narrow, iPhone-like view (corner radius ~0.43, k3 not observable): fitted with k3 fixed.
    runCase("narrow", {piw::LensModel::standard, cv::Matx33d(1700, 0, 641.5, 0, 1700, 362.0, 0, 0, 1), {0.05, 0, 0.0004, -0.0003, 0}}, w, h, 0.7, 0.5, 0.3);
    runCase("fisheye", {piw::LensModel::fisheye, cv::Matx33d(560, 0, 641.0, 0, 560, 362.5, 0, 0, 1), {0.04, -0.015, 0.006, -0.001}}, w, h, 0.45, 1.5, 0.5);

    // Crisp axis-aligned board (same as the XCTest): corners on pixel boundaries.
    {
        const int sq = 30, W = 640, H = 480, ox = 170, oy = 135, bpr = W + 32;
        std::vector<uint8_t> img(size_t(bpr * H), 255);
        for (int y = 0; y < 7 * sq; ++y)
            for (int x = 0; x < 10 * sq; ++x)
                if ((x / sq + y / sq) % 2 == 0) img[size_t((oy + y) * bpr + ox + x)] = 0;
        for (bool quick : {false, true}) {
            std::vector<float> xy;
            CHECK(piw::findChessboard(img.data(), W, H, size_t(bpr), kCols, kRows, xy, quick));
            double f = 0, rv = 0;
            const size_t n = xy.size() / 2;
            for (size_t i = 0; i < n; ++i) {
                const double ex = ox + (int(i) % kCols + 1) * sq - 0.5, ey = oy + (int(i) / kCols + 1) * sq - 0.5;
                const size_t r = n - 1 - i;
                f = std::max(f, std::hypot(xy[2 * i] - ex, xy[2 * i + 1] - ey));
                rv = std::max(rv, std::hypot(xy[2 * r] - ex, xy[2 * r + 1] - ey));
            }
            std::printf("crisp board quick=%d worst %.3f px\n", int(quick), std::min(f, rv));
            CHECK(std::min(f, rv) < 0.3);
        }
    }

    // Tablet-sized board under the iPhone: 1920x1080, squares ~18 px. The quick detector must
    // still find it (full-resolution fallback) and the accurate one must be sub-pixel.
    {
        const Lens phone{piw::LensModel::standard, cv::Matx33d(1400, 0, 960.5, 0, 1400, 539.5, 0, 0, 1), {0.1, -0.2, 0, 0, 0.1}};
        const int W = 1920, H = 1080;
        const cv::Vec3d center((kCols - 1) * kSq / 2, (kRows - 1) * kSq / 2, 0);
        std::vector<cv::Point3d> board;
        for (int y = 0; y < kRows; ++y)
            for (int x = 0; x < kCols; ++x) board.emplace_back(x * kSq, y * kSq, 0);
        int quickOK = 0, accurateOK = 0;
        double worst = 0, sum = 0, quickMs = 0, accurateMs = 0;
        size_t count = 0;
        for (int k = 0; k < 4; ++k) {
            const cv::Vec3d rvec(0.25 * (k % 2), -0.2 * (k / 2), 0.3 * k);
            cv::Matx33d R;
            cv::Rodrigues(rvec, R);
            const cv::Vec3d tvec = cv::Vec3d(0.3 * (k - 1.5), 0.15 * (k % 2), 1.94) - R * center;
            const cv::Mat img = render(phone, rvec, tvec, W, H);
            std::vector<float> q, a;
            auto t0 = cv::getTickCount();
            if (piw::findChessboard(img.data, W, H, size_t(W), kCols, kRows, q, true)) ++quickOK;
            auto t1 = cv::getTickCount();
            const bool ok = piw::findChessboard(img.data, W, H, size_t(W), kCols, kRows, a, false);
            auto t2 = cv::getTickCount();
            quickMs += double(t1 - t0) / cv::getTickFrequency() * 1000 / 4;
            accurateMs += double(t2 - t1) / cv::getTickFrequency() * 1000 / 4;
            if (!ok) continue;
            ++accurateOK;
            std::vector<cv::Point2d> e;
            project(phone, board, rvec, tvec, e);
            double f = 0, rv = 0, fs = 0, rs = 0;
            const size_t n = e.size();
            for (size_t i = 0; i < n; ++i) {
                const double ef = std::hypot(a[2 * i] - e[i].x, a[2 * i + 1] - e[i].y);
                const double er = std::hypot(a[2 * i] - e[n - 1 - i].x, a[2 * i + 1] - e[n - 1 - i].y);
                f = std::max(f, ef);
                rv = std::max(rv, er);
                fs += ef;
                rs += er;
            }
            worst = std::max(worst, std::min(f, rv));
            sum += std::min(fs, rs);
            count += n;
        }
        std::printf("small board 1920x1080: quick %d/4 (%.0f ms), accurate %d/4 (%.0f ms), corner error mean %.3f worst %.3f px\n",
                    quickOK, quickMs, accurateOK, accurateMs, sum / double(count), worst);
        CHECK(quickOK == 4 && accurateOK == 4);
        CHECK(sum / double(count) < 0.15);
        CHECK(worst < 0.8);
    }

    // 5 views facing the camera squarely: the fit error is tiny but the focal length is not
    // pinned down (it trades off against distance), and OpenCV's std doesn't notice. This is why
    // the app requires tilted views (CalibrationViewCollector) before it calibrates.
    {
        const Lens truth{piw::LensModel::standard, cv::Matx33d(950, 0, 645.5, 0, 950, 358.2, 0, 0, 1), {-0.12, 0.09, 0.0008, -0.0005, -0.02}};
        std::vector<cv::Point3d> board;
        for (int y = 0; y < kRows; ++y)
            for (int x = 0; x < kCols; ++x) board.emplace_back(x * kSq, y * kSq, 0);
        const cv::Vec3d center((kCols - 1) * kSq / 2, (kRows - 1) * kSq / 2, 0);
        std::vector<std::vector<float>> views;
        for (int k = 0; k < 5; ++k) {
            const cv::Vec3d rvec(0.02 * (k % 2), -0.02 * (k / 2), 0.4 * k);
            cv::Matx33d R;
            cv::Rodrigues(rvec, R);
            const cv::Vec3d tvec = cv::Vec3d(0.12 * (k - 2), 0.05 * ((k % 3) - 1), 0.5) - R * center;
            const cv::Mat img = render(truth, rvec, tvec, w, h);
            std::vector<float> c;
            if (piw::findChessboard(img.data, w, h, size_t(w), kCols, kRows, c)) views.push_back(c);
        }
        CHECK(views.size() >= 4);
        const auto r = piw::calibrateLens(views, kCols, kRows, kSq, w, h, piw::LensModel::standard);
        std::printf("flat views only: %zu views, rms %.3f px, fx %.1f (true 950), focal std %.1f px (%.2f%%)\n",
                    views.size(), r.rmsPx, r.K[0], r.focalStdPx, 100 * r.focalStdPx / r.K[0]);
        CHECK(r.ok);

        // The app's minimum: add 3 views per axis that just pass the tilt cue (>= 0.05).
        int lr = 0, tb = 0;
        for (int k = 0; k < 6; ++k) {
            const double a = (k % 2 ? -1 : 1) * 0.42;
            const cv::Vec3d rvec(k < 3 ? a : 0, k < 3 ? 0 : a, 0.3 * k);
            cv::Matx33d R;
            cv::Rodrigues(rvec, R);
            const cv::Vec3d tvec = cv::Vec3d(0.08 * (k % 3 - 1), 0.04 * (k % 2), 0.5) - R * center;
            std::vector<float> c;
            if (!piw::findChessboard(render(truth, rvec, tvec, w, h).data, w, h, size_t(w), kCols, kRows, c)) continue;
            auto len = [&](int p, int q) { return std::hypot(c[2 * p] - c[2 * q], c[2 * p + 1] - c[2 * q + 1]); };
            const int n = kCols * kRows;
            lr += std::fabs(std::log(len(n - kCols, 0) / len(n - 1, kCols - 1))) >= 0.05;
            tb += std::fabs(std::log(len(kCols - 1, 0) / len(n - 1, n - kCols))) >= 0.05;
            views.push_back(c);
        }
        const auto r2 = piw::calibrateLens(views, kCols, kRows, kSq, w, h, piw::LensModel::standard);
        std::printf("plus minimum tilt (%d left-right, %d top-bottom): fx %.1f (true 950)\n", lr, tb, r2.K[0]);
        CHECK(lr >= 3 && tb >= 3);
        CHECK(r2.ok && std::fabs(r2.K[0] / 950 - 1) < 0.01);
    }

    std::vector<float> none;
    cv::Mat blank(200, 300, CV_8UC1, cv::Scalar(128));
    CHECK(!piw::findChessboard(blank.data, 300, 200, 300, kCols, kRows, none));
    CHECK(!piw::calibrateLens({}, kCols, kRows, kSq, w, h, piw::LensModel::standard).ok);
    std::printf("calib_smoke: OK\n");
    return 0;
}
