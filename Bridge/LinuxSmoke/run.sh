#!/bin/bash
# Builds and runs the C++ core smoke test on Linux against a static OpenCV install.
#   bash Bridge/LinuxSmoke/run.sh OPENCV_DIR   (as produced by scripts/build-opencv.sh)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
prefix="${1:?usage: run.sh OPENCV_DIR}"
out="$(mktemp -d)"
libs=$(find "$prefix/lib" -name '*.a')
for test in core_smoke calib_smoke; do
    # shellcheck disable=SC2086
    g++ -std=c++17 -O2 -I"$here/../Core" -I"$prefix/include" \
        "$here/$test.cpp" "$here/../Core/PIWVisionCore.cpp" \
        -Wl,--start-group $libs -Wl,--end-group -lz -ldl -lpthread -o "$out/$test"
    "$out/$test"
done
