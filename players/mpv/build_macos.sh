#!/bin/bash
# Builds what RIFE Kit for macOS plays and reads videos with, on a Mac with an Apple processor:
#   players/mpv/build_macos.sh <work folder> <output folder>
# The output folder gets lib: libmpv with our filter, FFmpeg's libraries and MoltenVK; bin: ffmpeg and ffprobe, which look for the libraries in the folder `Frameworks` of the
# program that they are a part of; the headers of mpv; the licenses of everything in it; and mpv-sources.tar.xz: all sources with our changes, for the release.
#
# LGPL 2.1 or later: mpv without its GPL parts, and no library under the GPL. Each library is a file of its own that can be exchanged.
# It draws with Vulkan on MoltenVK and decodes with VideoToolbox or on the CPU. Tools: Xcode, cmake, meson, ninja, pkg-config, GNU tar, xz, python3.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1" "$2"
work=$(cd "$1" && pwd) out=$(cd "$2" && pwd) prefix=$work/prefix
jobs=${RIFE_JOBS:-$(sysctl -n hw.ncpu)}
export MACOSX_DEPLOYMENT_TARGET=13.0 # as rife.cpp
cd "$work"
mkdir -p src build "$prefix/lib/pkgconfig" "$prefix/include"
. "$here/sources.sh"
all="mpv ffmpeg libplacebo libass dav1d freetype fribidi harfbuzz lcms2 shaderc uchardet"
for name in $all; do fetch "$name"; done
[ -d src/shaderc/third_party/glslang ] || python3 src/shaderc/utils/git-sync-deps > /dev/null 2>&1 # in the versions that this shaderc names
patch_mpv

export PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig PKG_CONFIG_PATH=
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CC CXX AR
with_meson() { # name, options
  meson setup --reconfigure "build/$1" "src/$1" --prefix "$prefix" --libdir lib --buildtype release --default-library static --prefer-static --wrap-mode nodownload \
    "${@:2}" > "build/$1.log" || { tail -40 "build/$1.log"; return 1; }
  ninja -C "build/$1" -j "$jobs" >> "build/$1.log" || { tail -40 "build/$1.log"; return 1; }
  meson install -C "build/$1" --quiet --no-rebuild
}
with_cmake() { # name, options
  cmake -S "src/$1" -B "build/$1" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "${@:2}" > "build/$1.log"
  cmake --build "build/$1" --target install --parallel "$jobs" >> "build/$1.log" || { tail -40 "build/$1.log"; return 1; }
}

if step moltenvk; then
  # Vulkan's headers and the library as Khronos publishes them; from the sources it takes Xcode ten minutes
  curl -sSfL -o moltenvk.tar "https://github.com/KhronosGroup/MoltenVK/releases/download/$(version moltenvk)/MoltenVK-macos.tar"
  echo "f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e  moltenvk.tar" | shasum -a 256 -c -
  mkdir -p src/moltenvk && tar -xf moltenvk.tar -C src/moltenvk --strip-components 1
  cp -R src/moltenvk/MoltenVK/include/ "$prefix/include/"
  lipo -thin arm64 -output "$prefix/lib/libMoltenVK.dylib" src/moltenvk/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib
  headers=$(awk '/define VK_HEADER_VERSION / {print $3}' "$prefix/include/vulkan/vulkan_core.h")
  printf 'Name: vulkan\nDescription: MoltenVK\nVersion: 1.4.%s\nLibs: -L%s/lib -lMoltenVK\nCflags: -I%s/include\n' "$headers" "$prefix" "$prefix" \
    > "$prefix/lib/pkgconfig/vulkan.pc"
  finish moltenvk
fi
if step uchardet; then
  with_cmake uchardet -DBUILD_BINARY=OFF
  perl -pi -e 's/-lstdc\+\+/-lc++/' "$prefix/lib/pkgconfig/uchardet.pc"
  finish uchardet
fi
if step lcms2; then
  with_meson lcms2 -Dutils=false -Dtests=disabled -Djpeg=disabled -Dtiff=disabled
  finish lcms2
fi
if step freetype; then
  with_meson freetype -Dzlib=internal -Dpng=disabled -Dbzip2=disabled -Dbrotli=disabled -Dharfbuzz=disabled
  finish freetype
fi
if step fribidi; then
  with_meson fribidi -Dtests=false -Ddocs=false -Dbin=false
  finish fribidi
fi
if step harfbuzz; then
  with_meson harfbuzz -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dfreetype=enabled -Dcairo=disabled -Dglib=disabled -Dgobject=disabled -Dpng=disabled \
    -Dzlib=disabled -Dicu=disabled -Dcoretext=disabled
  finish harfbuzz
fi
if step libass; then
  with_meson libass -Dfontconfig=disabled -Dcoretext=enabled -Dlibunibreak=disabled -Dasm=enabled
  finish libass
fi
if step dav1d; then
  with_meson dav1d -Denable_tools=false -Denable_tests=false
  finish dav1d
fi
if step shaderc; then
  with_cmake shaderc -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON -DSHADERC_SKIP_COPYRIGHT_CHECK=ON -DSPIRV_SKIP_EXECUTABLES=ON -DSPIRV_SKIP_TESTS=ON \
    -DENABLE_GLSLANG_BINARIES=OFF
  sed 's/^Libs:.*/& -lc++/' "$prefix/lib/pkgconfig/shaderc_combined.pc" > "$prefix/lib/pkgconfig/shaderc.pc"
  rm -f "$prefix"/lib/libshaderc_shared*
  finish shaderc
fi
if step libplacebo; then
  with_meson libplacebo -Dvulkan=enabled -Dopengl=disabled -Dd3d11=disabled -Dshaderc=enabled -Dglslang=disabled -Dlcms=enabled -Dlibdovi=disabled -Dunwind=disabled \
    -Ddemos=false -Dtests=false
  finish libplacebo
fi
if step ffmpeg; then
  mkdir -p build/ffmpeg
  join() { local IFS=,; echo "$*"; }
  # Everything that plays; encoders, muxers and filters as far as `rife` needs them (cli/media.cpp, cli/interpolate.cpp), and pictures for screenshots
  (cd build/ffmpeg && ../../src/ffmpeg/configure --prefix="$prefix" --pkg-config=pkg-config --pkg-config-flags=--static \
    --extra-cflags="-I$prefix/include" --extra-ldflags="-L$prefix/lib -Wl,-rpath,@loader_path/../../Frameworks" --install-name-dir=@rpath --extra-libs=-liconv \
    --enable-shared --disable-static --disable-autodetect --disable-debug --disable-doc --disable-ffplay --disable-devices \
    --disable-encoders --disable-muxers --disable-filters \
    --enable-videotoolbox --enable-audiotoolbox --enable-securetransport --enable-libdav1d --enable-zlib --enable-iconv --enable-indev=lavfi \
    --enable-encoder="$(join {h264,hevc}_videotoolbox prores_ks aac pcm_s16le pcm_s24le png mjpeg rawvideo wrapped_avframe mov_text srt ass)" \
    --enable-muxer=mp4,mov,matroska,nut,yuv4mpegpipe,rawvideo,image2,image2pipe,null,spdif \
    --enable-filter="$(join color scale format setsar showinfo fps setpts asetpts trim atrim atempo aresample aformat null anull \
      transpose hflip vflip rotate crop pad bwdif hwdownload)" > ../ffmpeg.log 2>&1 \
    && make -s -j "$jobs" >> ../ffmpeg.log 2>&1 && make -s install >> ../ffmpeg.log 2>&1) || { tail -40 build/ffmpeg.log; exit 1; }
  finish ffmpeg
fi
echo "== mpv"
# With a preference for static libraries meson does not find iconv, which is a part of macOS
LDFLAGS=-liconv meson setup --reconfigure build/mpv src/mpv --prefix "$prefix" --libdir lib --buildtype release --prefer-static --wrap-mode nodownload \
  -Dgpl=false -Dcplayer=false -Dlibmpv=true -Dbuild-date=false -Dmanpage-build=disabled -Drife=enabled -Dvulkan=enabled -Dmacembed=enabled -Dcocoa=disabled \
  -Dswift-build=disabled -Dcoreaudio=enabled -Davfoundation=disabled -Daudiounit=disabled -Dgl=disabled -Dvideotoolbox-pl=disabled -Dlua=disabled -Dzimg=disabled \
  -Duchardet=enabled -Dlcms2=enabled -Diconv=enabled -Djavascript=disabled -Dvapoursynth=disabled -Dlibcurl=disabled > build/mpv.log || { tail -40 build/mpv.log; exit 1; }
ninja -C build/mpv -j "$jobs" >> build/mpv.log || { grep -A8 'error:' build/mpv.log | head -80; tail -20 build/mpv.log; exit 1; }
meson install -C build/mpv --quiet --no-rebuild

rm -rf "${out:?}"/{lib,bin,include,licenses}
mkdir -p "$out/lib" "$out/bin" "$out/include"
for file in "$prefix"/lib/lib{mpv,avcodec,avdevice,avfilter,avformat,avutil,swresample,swscale,MoltenVK}.dylib; do
  # Under the name by which the others ask for it
  name=$(basename "$(otool -D "$file" | tail -1)")
  strip -x -o "$out/lib/$name" "$(realpath "$file")"
  install_name_tool -id "@rpath/$name" "$out/lib/$name"
done
for name in ffmpeg ffprobe; do strip -o "$out/bin/$name" "$prefix/bin/$name"; done
cp -R "$prefix/include/mpv" "$out/include/"
# shellcheck disable=SC2086  # a list of names
pack_sources "$out" $all
cp src/moltenvk/LICENSE "$out/licenses/moltenvk-LICENSE.txt"
# Nothing of this computer, such as Homebrew's libraries, may be asked for
if otool -L "$out"/lib/*.dylib "$out"/bin/* | grep '^\s' | grep -vE '@rpath/|/usr/lib/|/System/Library/'; then
  echo "asks for files of this computer" >&2 && exit 1
fi
du -h "$out"/{lib,bin}/* "$out/mpv-sources.tar.xz"
