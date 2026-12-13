#!/bin/bash
# Builds the minimal static OpenCV the app needs: core, imgproc, calib3d, features2d, flann,
# objdetect (ArUco). Used by CI on macOS (for the app) and on Linux (bridge core smoke test).
#
#   bash scripts/build-opencv.sh OUT_DIR
#
# OUT_DIR gets: include/opencv2/..., lib/*.a (macOS: one combined lib/libopencv.a), VERSION.
# Env: OPENCV_VERSION (default 4.11.0), OPENCV_SRC (use an existing source tree),
#      OPENCV_ARCH (macOS only, default x86_64: the owner's Mac is Intel).
set -euo pipefail

VERSION="${OPENCV_VERSION:-4.11.0}"
OUT="${1:?usage: build-opencv.sh OUT_DIR}"
work="$(mktemp -d)"

src="${OPENCV_SRC:-}"
if [ -z "$src" ]; then
    curl -fsSL "https://github.com/opencv/opencv/archive/refs/tags/$VERSION.tar.gz" | tar xz -C "$work"
    src="$work/opencv-$VERSION"
fi

# shellcheck disable=SC2054  # commas belong to the BUILD_LIST value
flags=(
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$work/install"
    -DBUILD_SHARED_LIBS=OFF
    -DBUILD_LIST=core,imgproc,calib3d,features2d,flann,objdetect
    -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_opencv_apps=OFF -DBUILD_DOCS=OFF
    -DBUILD_JAVA=OFF -DBUILD_opencv_python3=OFF -DBUILD_opencv_python2=OFF -DBUILD_opencv_js=OFF
    -DWITH_OPENCL=OFF -DWITH_IPP=OFF -DWITH_ITT=OFF -DWITH_EIGEN=OFF -DWITH_LAPACK=OFF -DWITH_OPENEXR=OFF
    -DWITH_FFMPEG=OFF -DWITH_GSTREAMER=OFF -DWITH_V4L=OFF -DWITH_GTK=OFF -DWITH_QT=OFF -DWITH_PROTOBUF=OFF
    -DWITH_ADE=OFF -DWITH_JPEG=OFF -DWITH_PNG=OFF -DWITH_TIFF=OFF -DWITH_WEBP=OFF -DWITH_OPENJPEG=OFF
    -DWITH_JASPER=OFF -DWITH_IMGCODEC_HDR=OFF -DWITH_TBB=OFF -DWITH_OPENMP=OFF -DWITH_FLATBUFFERS=OFF
    -DWITH_VA=OFF -DWITH_AVFOUNDATION=OFF -DOPENCV_GENERATE_PKGCONFIG=OFF
)

os="$(uname -s)"
if [ "$os" = Darwin ]; then
    arch="${OPENCV_ARCH:-x86_64}"
    # On an Apple Silicon runner CMake reports the host CPU (arm64) and OpenCV picks its CPU
    # features from that. CMAKE_APPLE_SILICON_PROCESSOR makes CMake treat the host as $arch
    # (configure-time test programs then run under Rosetta).
    flags+=(-DCMAKE_APPLE_SILICON_PROCESSOR="$arch" -DCMAKE_OSX_ARCHITECTURES="$arch"
            -DCMAKE_SYSTEM_PROCESSOR="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0)
    jobs="$(sysctl -n hw.ncpu)"
else
    jobs="$(nproc)"
fi

cmake -S "$src" -B "$work/build" "${flags[@]}" | tee "$work/cmake.log"
grep -E "Detected processor|To be built" "$work/cmake.log"
if [ "$os" = Darwin ]; then
    grep -q "Detected processor: $arch" "$work/cmake.log" || { echo "OpenCV did not target $arch" >&2; exit 1; }
fi
cmake --build "$work/build" --target install -j "$jobs"

mkdir -p "$OUT/lib" "$OUT/include"
rm -rf "$OUT/include/opencv2"
cp -R "$work/install/include/opencv4/opencv2" "$OUT/include/"
libs=()
while IFS= read -r f; do libs+=("$f"); done < <(find "$work/install" -name '*.a')
[ ${#libs[@]} -gt 0 ] || { echo "no static libraries built" >&2; exit 1; }

if [ "$os" = Darwin ]; then
    libtool -static -o "$OUT/lib/libopencv.a" "${libs[@]}"
    lipo -info "$OUT/lib/libopencv.a"
    lipo -archs "$OUT/lib/libopencv.a" | grep -qx "$arch"
    otool -l "$OUT/lib/libopencv.a" | grep -m1 -A3 LC_BUILD_VERSION | grep minos
else
    cp "${libs[@]}" "$OUT/lib/"
fi
echo "$VERSION" > "$OUT/VERSION"
echo "OpenCV $VERSION installed to $OUT"
