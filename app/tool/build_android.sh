#!/bin/bash
# Builds RIFE Kit for Android (arm64), on Linux:
#   ANDROID_HOME=<SDK> ANDROID_NDK=<NDK r29> JAVA_HOME=<JDK 17> tool/build_android.sh <player> <model.gguf> [release|debug]
# <player>: the output folder of players/mpv/build_android.sh. With RIFE_HEXAGON_SDK set, the DSP of a Snapdragon is used too (docs/hexagon.md): v81, the
# generation that src/engine/vulkan/hexagon/hexagon.cpp calls tested.
# The engine for web sites comes from web/, built before (`npm run build` there); Node has to be in the PATH.
# RIFE_REPORTS_ADDRESS: where reports go (docs/release.md); without it the app sends none.
# The APK is in build/app/outputs/flutter-apk, signed with the debug key of this computer: for tests, not for others.
set -euo pipefail

player=$(realpath "$1") model=$(realpath "$2") mode=${3:-release}
app=$(dirname "$(dirname "$(realpath "$0")")")
: "${ANDROID_HOME:?}" "${ANDROID_NDK:?}" "${JAVA_HOME:?}"
bin=$(echo "$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin)
made=$app/build/android
libs=$made/lib/arm64-v8a program=$made/assets/program
rm -rf "$made/lib" "$made/assets"
mkdir -p "$libs" "$program/player/settings" "$program/models"

cmake -S "$app/.." -B "$made/rife" -G Ninja -DCMAKE_BUILD_TYPE=Release -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" -DRIFE_OPPONENTS=ON -DRIFE_HEXAGON_SDK="${RIFE_HEXAGON_SDK:-}" > /dev/null
cmake --build "$made/rife" --parallel "${RIFE_JOBS:-$(nproc)}" --target librife.so rife_program > /dev/null  # for Ninja "rife" is the program
"$bin/llvm-strip" -o "$libs/librife.so" "$made/rife/librife.so"
"$bin/llvm-strip" -o "$libs/librife_program.so" "$made/rife/rife"  # Android unpacks only names like these
[ -z "${RIFE_HEXAGON_SDK:-}" ] || cp "$made/rife/librife_dsp_v81.so" "$libs/"
cp "$player"/lib/arm64-v8a/*.so "$libs/"
"$bin/aarch64-linux-android31-clang" -shared -O2 -Wall -Wextra -Werror -fvisibility=hidden -s -I"$player/include" -o "$libs/libmpv_host.so" \
  "$app/native/mpv_host.c" -L"$libs" -lmpv -lavcodec

# The player for the videos of web pages (MpvClient.kt)
"$bin/aarch64-linux-android31-clang" -shared -O2 -Wall -Wextra -Werror -fvisibility=hidden -s -I"$player/include" -o "$libs/libmpv_client.so" \
  "$app/native/mpv_client.c" -L"$libs" -lmpv -lavcodec

node "$app/../web/webview/build.mjs" "$made/assets/web"

cp "$app/player/mpv.conf" "$program/player/settings/"
cp "$model" "$program/models/"
cp -r "$player/licenses" "$program/"
cp "$app/../LICENSE" "$program/licenses/rife.cpp-LICENSE.txt"
cp "$app/../NOTICE" "$program/licenses/rife.cpp-NOTICE.txt"

cd "$app"
flutter build apk "--$mode" --target-platform android-arm64 --dart-define=REPORTS="${RIFE_REPORTS_ADDRESS:-}"
