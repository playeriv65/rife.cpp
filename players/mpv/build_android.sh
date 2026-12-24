#!/bin/bash
# Builds what RIFE Kit for Android plays and reads videos with, on Linux:
#   ANDROID_NDK=<NDK r29> players/mpv/build_android.sh <work folder> <output folder>
# The output folder gets lib/arm64-v8a: libmpv.so with our filter, FFmpeg's libraries, and its programs ffmpeg and ffprobe under names that Android unpacks;
# the headers that the app's own library needs; the licenses of everything in it; and mpv-sources.tar.xz: all sources with our changes, for the release.
#
# mpv is under the LGPL 2.1 or later, without its GPL parts. FFmpeg, without --enable-gpl, is under the LGPL 3 or later here: it opens https with Mbed TLS (Apache 2.0),
# for which it asks for --enable-version3. Each is a file of its own that can be exchanged.
# It decodes with MediaCodec or on the CPU and draws with OpenGL ES. Tools: meson, ninja, make, pkg-config, python3 with jinja2.
set -euo pipefail

here=$(dirname "$(realpath "$0")")
mkdir -p "$1" "$2"
work=$(realpath "$1") out=$(realpath "$2") prefix=$(realpath "$1")/prefix
jobs=${RIFE_JOBS:-$(nproc)}
api=29
bin=$(echo "${ANDROID_NDK:?}"/toolchains/llvm/prebuilt/*/bin)
host=aarch64-linux-android
cd "$work"
mkdir -p src build "$prefix/lib/pkgconfig"
. "$here/sources.sh"
all="mpv ffmpeg libplacebo libass dav1d freetype fribidi harfbuzz lcms2 mbedtls uchardet"
for name in $all; do fetch "$name"; done
patch_mpv

export PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig PKG_CONFIG_PATH=
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CC CXX AR
cat > cross.ini <<INI
[binaries]
c = '$bin/$host$api-clang'
cpp = '$bin/$host$api-clang++'
ar = '$bin/llvm-ar'
nm = '$bin/llvm-nm'
strip = '$bin/llvm-strip'
pkg-config = 'pkg-config'
[built-in options]
c_args = ['-I$prefix/include']
cpp_args = ['-I$prefix/include']
c_link_args = ['-L$prefix/lib']
cpp_link_args = ['-L$prefix/lib', '-static-libstdc++']
[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
INI
with_meson() {  # name, options
  meson setup --reconfigure "build/$1" "src/$1" --cross-file cross.ini --prefix "$prefix" --libdir lib --buildtype release --default-library static \
    --prefer-static --wrap-mode nodownload "${@:2}" > "build/$1.log"
  ninja -C "build/$1" -j "$jobs" >> "build/$1.log"
  meson install -C "build/$1" --quiet --no-rebuild
}

with_cmake() {  # name, options
  cmake -S "src/$1" -B "build/$1" -G Ninja -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" -DANDROID_ABI=arm64-v8a \
    -DANDROID_PLATFORM=$api -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF "${@:2}" > "build/$1.log"
  cmake --build "build/$1" --target install --parallel "$jobs" >> "build/$1.log"
}

if step uchardet; then
  with_cmake uchardet -DBUILD_BINARY=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  # mpv is linked as C; this and libplacebo need the library of C++, which Android does not have for apps
  sed -i 's/-lstdc++/-lc++_static -lc++abi/' "$prefix/lib/pkgconfig/uchardet.pc"
  finish uchardet
fi
if step mbedtls; then
  # FFmpeg opens links in several threads
  for name in MBEDTLS_THREADING_C MBEDTLS_THREADING_PTHREAD; do python3 src/mbedtls/scripts/config.py -f src/mbedtls/include/mbedtls/mbedtls_config.h set $name; done
  with_cmake mbedtls -DENABLE_PROGRAMS=OFF -DENABLE_TESTING=OFF -DGEN_FILES=OFF
  finish mbedtls
fi
if step lcms2; then
  with_meson lcms2 -Dutils=false -Dtests=disabled -Djpeg=disabled -Dtiff=disabled
  finish lcms2
fi
if step freetype; then
  with_meson freetype -Dzlib=system -Dpng=disabled -Dbzip2=disabled -Dbrotli=disabled -Dharfbuzz=disabled
  finish freetype
fi
if step fribidi; then
  with_meson fribidi -Dtests=false -Ddocs=false -Dbin=false
  finish fribidi
fi
if step harfbuzz; then
  with_meson harfbuzz -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dfreetype=enabled -Dcairo=disabled -Dglib=disabled -Dgobject=disabled -Dpng=disabled \
    -Dzlib=disabled -Dicu=disabled
  finish harfbuzz
fi
if step libass; then
  # Android has no list of fonts that libass could ask: the app names some of the system's (sub-fonts-dir)
  with_meson libass -Dfontconfig=disabled -Drequire-system-font-provider=false -Dlibunibreak=disabled -Dasm=enabled
  finish libass
fi
if step dav1d; then
  with_meson dav1d -Denable_tools=false -Denable_tests=false
  finish dav1d
fi
if step libplacebo; then
  with_meson libplacebo -Dvulkan=disabled -Dopengl=enabled -Dd3d11=disabled -Dshaderc=disabled -Dglslang=disabled -Dlcms=enabled -Dlibdovi=disabled \
    -Dunwind=disabled -Ddemos=false -Dtests=false
  finish libplacebo
fi
if step ffmpeg; then
  mkdir -p build/ffmpeg
  join() { local IFS=,; echo "$*"; }
  # Everything that plays; encoders, muxers and filters as far as `rife` needs them (cli/media.cpp, cli/interpolate.cpp), and pictures for screenshots
  (cd build/ffmpeg && ../../src/ffmpeg/configure --arch=aarch64 --cpu=armv8-a --target-os=android --enable-cross-compile \
    --cc="$bin/$host$api-clang" --cxx="$bin/$host$api-clang++" --ar="$bin/llvm-ar" --nm="$bin/llvm-nm" --ranlib="$bin/llvm-ranlib" --strip="$bin/llvm-strip" \
    --pkg-config=pkg-config --pkg-config-flags=--static --prefix="$prefix" --extra-cflags="-I$prefix/include" --extra-ldflags="-L$prefix/lib -Wl,--gc-sections" \
    --enable-shared --disable-static --disable-autodetect --disable-debug --disable-doc --disable-ffplay --disable-devices \
    --disable-encoders --disable-muxers --disable-filters \
    --enable-jni --enable-mediacodec --enable-libdav1d --enable-zlib --enable-iconv --enable-version3 --enable-mbedtls --enable-indev=lavfi \
    --enable-encoder="$(join {h264,hevc,av1}_mediacodec prores_ks aac pcm_s16le pcm_s24le png mjpeg rawvideo wrapped_avframe mov_text srt ass)" \
    --enable-muxer=mp4,mov,matroska,nut,yuv4mpegpipe,rawvideo,image2,image2pipe,null,spdif \
    --enable-filter="$(join color scale format setsar showinfo fps setpts asetpts trim atrim atempo aresample aformat null anull \
      transpose hflip vflip rotate crop pad bwdif hwdownload)" > ../ffmpeg.log \
    && make -s -j "$jobs" 2>> ../ffmpeg.log && make -s install >> ../ffmpeg.log)
  finish ffmpeg
fi
echo "== mpv"
meson setup --reconfigure build/mpv src/mpv --cross-file cross.ini --prefix "$prefix" --libdir lib --buildtype release --prefer-static --wrap-mode nodownload \
  -Dgpl=false -Dcplayer=false -Dlibmpv=true -Dbuild-date=false -Dmanpage-build=disabled -Drife=enabled -Degl-android=enabled -Dandroid-media-ndk=enabled \
  -Daaudio=enabled -Daudiotrack=enabled -Dopensles=disabled -Dlua=disabled -Dzimg=disabled -Duchardet=enabled -Dlcms2=enabled -Diconv=enabled -Dvulkan=disabled \
  -Djavascript=disabled -Dvapoursynth=disabled -Dlibcurl=disabled -Db_lundef=true > build/mpv.log
ninja -C build/mpv -j "$jobs" >> build/mpv.log
meson install -C build/mpv --quiet --no-rebuild

libs=$out/lib/arm64-v8a
mkdir -p "$libs" "$out/include"
for file in "$prefix"/lib/lib{mpv,avcodec,avdevice,avfilter,avformat,avutil,swresample,swscale}.so; do "$bin/llvm-strip" -o "$libs/$(basename "$file")" "$(realpath "$file")"; done
# Android unpacks only names like these, and starts programs from nowhere but there
for name in ffmpeg ffprobe; do "$bin/llvm-strip" -o "$libs/lib$name.so" "$prefix/bin/$name"; done
cp -r "$prefix/include/mpv" "$out/include/"
mkdir -p "$out/include/libavcodec" && cp "$prefix/include/libavcodec/jni.h" "$out/include/libavcodec/"
# shellcheck disable=SC2086  # a list of names
pack_sources "$out" $all
for file in COPYING.LGPLv3 COPYING.GPLv3; do cp "src/ffmpeg/$file" "$out/licenses/ffmpeg-$file.txt"; done  # the first one refers to the second
du -h "$libs"/*
