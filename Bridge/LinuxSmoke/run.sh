#!/bin/bash
# Builds and runs the C++ core smoke test on Linux against a static OpenCV install.
#   bash Bridge/LinuxSmoke/run.sh OPENCV_DIR   (as produced by scripts/build-opencv.sh)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
prefix="${1:?usage: run.sh OPENCV_DIR}"
out="$(mktemp -d)"
# shellcheck disable=SC2046
g++ -std=c++17 -O2 -I"$here/../Core" -I"$prefix/include" \
    "$here/core_smoke.cpp" "$here/../Core/PIWVisionCore.cpp" \
    -Wl,--start-group $(find "$prefix/lib" -name '*.a') -Wl,--end-group -lz -ldl -lpthread -o "$out/core_smoke"
"$out/core_smoke"
"$out/core_smoke"
