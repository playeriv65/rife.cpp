#!/usr/bin/env bash
# The test of the values on an Android phone (pixels.py): build.sh <folder with the .so files of the app, app/build/android/lib/arm64-v8a> <player/include> <output folder>
# ANDROID_NDK, ANDROID_HOME (with platforms/android-36 and build-tools) and JAVA_HOME as for app/tool/build_android.sh
set -euo pipefail
libs=$1 include=$2 out=$3 here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
classes=$(mktemp -d)
trap 'rm -rf "$classes"' EXIT
android=$ANDROID_HOME/platforms/android-36/android.jar d8=$(ls "$ANDROID_HOME"/build-tools/*/lib/d8.jar | tail -1)
"$JAVA_HOME/bin/javac" -d "$classes" -classpath "$android" "$here/Pixels.java"
"$JAVA_HOME/bin/java" -cp "$d8" com.android.tools.r8.D8 --lib "$android" --min-api 34 --output "$classes" "$classes"/*.class
cp "$classes/classes.dex" "$out/pixels.dex"
cp "$libs"/*.so "$out/"
"$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android34-clang -O2 -Wall -Wextra -fPIC -shared -s -I"$include" -o "$out/libpixels.so" "$here/pixels.c" \
  -L"$libs" -lmpv_host -lnativewindow -Wl,-rpath-link="$libs"
