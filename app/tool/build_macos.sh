#!/bin/bash
# Builds RIFE Kit for macOS, on a Mac with an Apple processor:
#   tool/build_macos.sh <player> <model.gguf> [demo.mp4]
# <player>: the output folder of players/mpv/build_macos.sh. RIFE_REPORTS_ADDRESS: where reports go (docs/release.md); without it the app sends none.
# The result is build/macos/Build/Products/Release/RIFE Kit.app and build/RIFE-Kit-<version>-macos-arm64.dmg with it, signed "ad hoc", which says nothing about who
# made it: docs/macos.md.
set -euo pipefail

player=$(realpath "$1") model=$(realpath "$2") demo=${3:+$(realpath "$3")}
app=$(cd "$(dirname "$0")/.." && pwd)
made=$app/build/macos_parts
mkdir -p "$made"

cmake -S "$app/.." -B "$made/rife" -G Ninja -DCMAKE_BUILD_TYPE=Release > /dev/null
cmake --build "$made/rife"
cd "$app"
flutter build macos --release --dart-define=REPORTS="${RIFE_REPORTS_ADDRESS:-}"

kit="$app/build/macos/Build/Products/Release/RIFE Kit.app"
libraries=$kit/Contents/Frameworks inside=$kit/Contents/Resources
mkdir -p "$inside/tools/models" "$inside/player/settings" "$inside/licenses"
cp "$player"/lib/*.dylib "$libraries/"
strip -x -o "$libraries/librife.dylib" "$(realpath "$made/rife/librife.dylib")"
install_name_tool -id @rpath/librife.dylib "$libraries/librife.dylib"
clang -dynamiclib -O2 -Wall -Wextra -Werror -mmacosx-version-min=13.0 -fvisibility=hidden -I"$player/include" -install_name @rpath/libmpv_host.dylib \
  -o "$libraries/libmpv_host.dylib" native/mpv_host.c "$libraries"/libmpv.*.dylib
clang -O2 -Wall -Wextra -Werror -mmacosx-version-min=13.0 -I"$player/include" -Wl,-rpath,@loader_path/../../Frameworks -o "$inside/player/glance" \
  macos/native/glance.c "$libraries"/libmpv.*.dylib
strip -o "$inside/tools/rife" "$made/rife/rife"
cp "$player"/bin/* "$inside/tools/"
cp "$model" "$inside/tools/models/"
cp player/mpv.conf "$inside/player/settings/"
cp "$player"/licenses/* "$inside/licenses/"
cp ../LICENSE "$inside/licenses/rife.cpp-LICENSE.txt"
cp ../NOTICE "$inside/licenses/rife.cpp-NOTICE.txt"
if [ -n "$demo" ]; then mkdir -p "$inside/demo" && cp "$demo" "$inside/demo/tears-of-steel.mp4"; fi

# From the inside to the outside, as a signature covers the ones within
find "$libraries" -name '*.dylib' -exec codesign --force --sign - {} +
codesign --force --sign - "$inside"/tools/{rife,ffmpeg,ffprobe} "$inside/player/glance"
codesign --force --sign - "$kit"
codesign --verify --deep --strict "$kit"
du -sh "$kit"

# With a link beside it to drag it to
version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
image=$app/build/RIFE-Kit-$version-macos-arm64.dmg
rm -rf "$made/image" "$image"
mkdir "$made/image"
ditto "$kit" "$made/image/RIFE Kit.app"
ln -s /Applications "$made/image/Applications"
hdiutil create -quiet -volname "RIFE Kit" -srcfolder "$made/image" -format ULMO "$image"
du -h "$image"
