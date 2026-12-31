#!/bin/bash
# The program `rife` and the library with the C interface for Android (arm64, Android 12), as a package of the release for apps that start the program or play with our mpv, as
# RIFE Kit does. rife-android is for all others. On Linux:
#   ANDROID_NDK=<NDK r29> android/program.sh <folder for the archive>
# It also uses the DSP of a Snapdragon (docs/hexagon.md) when the matching program passes its checks. RIFE_HEXAGON_LLVM: the compiler for it, else it is downloaded.
set -euo pipefail
out=$(realpath "$1") root=$(dirname "$(dirname "$(realpath "$0")")")
cd "$root"
build=${RIFE_BUILD:-build-android} name=rife.cpp-program-android-arm64
strip=$(echo "${ANDROID_NDK:?}"/toolchains/llvm/prebuilt/*/bin/llvm-strip)
cmake -S . -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" -DRIFE_OPPONENTS=ON -DRIFE_HEXAGON=ON -DRIFE_HEXAGON_LLVM="${RIFE_HEXAGON_LLVM:-}" > /dev/null
cmake --build "$build" --parallel "${RIFE_JOBS:-$(nproc)}" --target librife.so rife_program rife_dsp > /dev/null # for Ninja "rife" is the program

work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
mkdir -p "$work/$name"/{lib,include}
"$strip" -o "$work/$name/lib/librife.so" "$build/librife.so"
"$strip" -o "$work/$name/lib/librife_program.so" "$build/rife" # Android unpacks only names like these
cp "$build"/librife_dsp_v*.so "$work/$name/lib/"
python3 tools/package.py protected "$work/$name/lib/librife.so" "$work/$name/lib/librife_program.so"
cp include/rife.h "$work/$name/include/"
cp LICENSE NOTICE "$work/$name/"
mkdir -p "$out"
archive=$out/rife.cpp-$(python3 tools/package.py tag | tr -d v)-program-android-arm64.tar.gz
tar -czf "$archive" --owner=root:0 --group=root:0 -C "$work" "$name"
sha256sum "$archive"
