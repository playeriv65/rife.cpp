#!/usr/bin/env bash
# The test on the screen of a phone (play.cpp): build.sh <build directory for the phone> <folder>, then push the folder and call show.sh there.
# ANDROID_NDK, ANDROID_SDK (with platforms/android-36 and build-tools) and JAVA_HOME: .env.example
set -euo pipefail
build=$1 out=$2 here=$(cd "$(dirname "$0")" && pwd)
: "${ANDROID_NDK:?}" "${ANDROID_SDK:?}" "${JAVA_HOME:?}"
android=$(ls "$ANDROID_SDK"/platforms/*/android.jar | tail -1) d8=$(ls "$ANDROID_SDK"/build-tools/*/lib/d8.jar | tail -1)
classes=$(mktemp -d)
trap 'rm -rf "$classes"' EXIT
mkdir -p "$out"
"$JAVA_HOME/bin/javac" -d "$classes" -classpath "$android" "$here/Show.java"
"$JAVA_HOME/bin/java" -cp "$d8" com.android.tools.r8.D8 --lib "$android" --min-api 34 --output "$classes" "$classes"/*.class
cp "$classes/classes.dex" "$out/show.dex"
"$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android34-clang++ -std=c++17 -O2 -Wall -Wextra -fPIC -shared -static-libstdc++ -s -I"$here/../../include" \
  "$here/play.cpp" -Wl,--whole-archive "$build/librife_static.a" -Wl,--no-whole-archive -lmediandk -lnativewindow -landroid -lsync -llog -ldl -o "$out/libshow.so"
cat > "$out/show.sh" << 'END'
cd "$(dirname "$0")" || exit
export SHOW_DIR=$PWD CLASSPATH=$PWD/show.dex
exec app_process "$PWD" Show "$@"
END
