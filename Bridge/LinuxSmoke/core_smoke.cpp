// Linux check of the C++ core (same assertions as Tests/PuttBridgeSmokeTests.swift).
// Build: see LinuxSmoke/run.sh
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include "PIWVisionCore.hpp"

#define CHECK(cond) do { if (!(cond)) { std::fprintf(stderr, "FAIL %s:%d %s\n", __FILE__, __LINE__, #cond); std::exit(1); } } while (0)

int main() {
    std::printf("OpenCV %s\n", piw::opencvVersion().c_str());
    CHECK(piw::opencvVersion().rfind("4.", 0) == 0);

    const int side = 120, w = 400, h = 300, ox = 150, oy = 90, stride = w + 16;
    const auto marker = piw::renderArucoMarker(2, side);
    CHECK(marker.size() == size_t(side * side));
    std::vector<uint8_t> canvas(size_t(stride * h), 255);
    for (int y = 0; y < side; ++y)
        for (int x = 0; x < side; ++x) canvas[size_t((oy + y) * stride + ox + x)] = marker[size_t(y * side + x)];

    const auto found = piw::detectArucoMarkers(canvas.data(), w, h, size_t(stride));
    CHECK(found.size() == 1);
    CHECK(found[0].id == 2);
    const double s = side, x0 = ox - 0.5, y0 = oy - 0.5;
    const double expected[8] = {x0, y0, x0 + s, y0, x0 + s, y0 + s, x0, y0 + s};
    for (int i = 0; i < 8; ++i) {
        std::printf("corner %d: %.3f (expected %.3f)\n", i, found[0].corners[i], expected[i]);
        CHECK(std::fabs(found[0].corners[i] - expected[i]) < 0.5);
    }

    CHECK(piw::renderArucoMarker(99, 100).empty());
    std::vector<uint8_t> blank(100 * 100, 255);
    CHECK(piw::detectArucoMarkers(blank.data(), 100, 100, 100).empty());
    std::printf("core_smoke: OK\n");
    return 0;
}
