#!/bin/bash
# Builds the mpv.exe that the player for Windows brings along, on Linux:
#   players/mpv/build_windows.sh <work folder> <output folder>
# The output folder gets mpv.exe, the licenses of everything in it, and mpv-sources.tar.xz: all sources with our changes, for the release.
#
# LGPL 2.1 or later: mpv without its GPL parts, and no library under the GPL. What is in it and in which version: sources.txt; our changes to mpv: patches/.
# It draws with Direct3D 11 only and decodes with it or on the CPU. The compiler and the tools are those of environment.yml (conda-forge).
set -euo pipefail

here=$(dirname "$(realpath "$0")")
mkdir -p "$1" "$2"
work=$(realpath "$1") out=$(realpath "$2") prefix=$(realpath "$1")/prefix
host=x86_64-w64-mingw32
cd "$work"
mkdir -p src build "$prefix/lib/pkgconfig"

version() { awk -v name="$1" '$1 == name {print $2}' "$here/sources.txt"; }
fetch() {  # with the submodules
  local url folder=src/$1
  [ -d "$folder" ] && return
  url=$(awk -v name="$1" '$1 == name {print $NF}' "$here/sources.txt")
  git init -q "$folder.part"
  git -C "$folder.part" fetch -q --depth 1 "$url" "$(version "$1")"
  git -C "$folder.part" -c advice.detachedHead=false checkout -q FETCH_HEAD
  git -C "$folder.part" submodule -q update --init --recursive --depth 1
  mv "$folder.part" "$folder"
}
for name in $(awk '!/^#/ {print $1}' "$here/sources.txt"); do fetch "$name"; done
[ -d src/shaderc/third_party/glslang ] || python3 src/shaderc/utils/git-sync-deps > /dev/null 2>&1  # in the versions that this shaderc names
if [ ! -e src/mpv/video/filter/rife.h ]; then
  git -C src/mpv apply "$here"/patches/*.patch
  cp "$here/../../include/rife.h" src/mpv/video/filter/
fi

export PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig PKG_CONFIG_PATH=
unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CC CXX AR  # those of an active conda environment are for another system
cat > cross.ini <<INI
[binaries]
c = ['$host-gcc', '-B$prefix/lib/']  # where meson looks for libraries without pkg-config
cpp = ['$host-g++', '-B$prefix/lib/']
ar = '$host-gcc-ar'
nm = '$host-gcc-nm'
strip = '$host-strip'
windres = '$host-windres'
dlltool = '$host-dlltool'
pkg-config = 'pkg-config'
nasm = 'nasm'
[built-in options]
c_args = ['-I$prefix/include', '-DICONV_CONST=']
cpp_args = ['-I$prefix/include', '-DICONV_CONST=']
c_link_args = ['-static', '-L$prefix/lib']
cpp_link_args = ['-static', '-L$prefix/lib']
[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
INI
cat > cross.cmake <<CMAKE
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER $host-gcc)
set(CMAKE_CXX_COMPILER $host-g++)
set(CMAKE_RC_COMPILER $host-windres)
set(CMAKE_FIND_ROOT_PATH $prefix)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
CMAKE
step() { echo "== $1"; [ -e "build/$1.done" ] && return 1 || return 0; }
finish() { touch "build/$1.done"; }
with_meson() {  # name, options
  meson setup --reconfigure "build/$1" "src/$1" --cross-file cross.ini --prefix "$prefix" --libdir lib --buildtype release --default-library static \
    --prefer-static --wrap-mode nodownload "${@:2}" > "build/$1.log"
  meson install -C "build/$1" --quiet
}
with_cmake() {
  cmake -S "src/$1" -B "build/$1" -G Ninja -DCMAKE_TOOLCHAIN_FILE="$work/cross.cmake" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "${@:2}" > "build/$1.log"
  cmake --build "build/$1" --target install > /dev/null
}

if step zlib; then
  make -s -C src/zlib -f win32/Makefile.gcc PREFIX=$host- install \
    BINARY_PATH="$prefix/bin" INCLUDE_PATH="$prefix/include" LIBRARY_PATH="$prefix/lib" > build/zlib.log
  finish zlib
fi
if step win-iconv; then
  with_cmake win-iconv -DBUILD_EXECUTABLE=OFF -DBUILD_TEST=OFF
  rm -f "$prefix/lib/libiconv.dll.a" "$prefix/bin/iconv.dll"
  finish win-iconv
fi
if step zimg; then
  (cd src/zimg && ./autogen.sh && ./configure --host=$host --prefix="$prefix" --disable-shared --enable-static && make -s -j "$(nproc)" && make -s install) \
    > build/zimg.log 2>&1
  finish zimg
fi
if step uchardet; then
  with_cmake uchardet -DBUILD_BINARY=OFF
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
  with_meson harfbuzz -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dfreetype=enabled -Dcairo=disabled -Dglib=disabled -Dgobject=disabled -Dpng=disabled -Dzlib=disabled \
    -Dicu=disabled
  finish harfbuzz
fi
if step libass; then
  with_meson libass -Dfontconfig=disabled -Ddirectwrite=enabled -Dlibunibreak=disabled -Dasm=enabled
  finish libass
fi
if step luajit; then
  make -s -C src/luajit amalg HOST_CC="gcc -m64" CROSS=$host- TARGET_SYS=Windows BUILDMODE=static PREFIX="$prefix" > build/luajit.log
  make -s -C src/luajit install TARGET_SYS=Windows PREFIX="$prefix" FILE_T=luajit.exe INSTALL_DEP= >> build/luajit.log
  sed -i 's/ -ldl//' "$prefix/lib/pkgconfig/luajit.pc"
  finish luajit
fi
if step dav1d; then
  with_meson dav1d -Denable_tools=false -Denable_tests=false
  finish dav1d
fi
if step spirv-cross; then
  with_cmake spirv-cross -DSPIRV_CROSS_SHARED=OFF -DSPIRV_CROSS_CLI=OFF -DSPIRV_CROSS_ENABLE_TESTS=OFF
  sed -e 's/^Name:.*/Name: spirv-cross-c-shared/' -e "s/^Libs:.*/Libs: -L\${libdir} -lspirv-cross-c -lspirv-cross-hlsl -lspirv-cross-msl -lspirv-cross-cpp \
-lspirv-cross-reflect -lspirv-cross-glsl -lspirv-cross-util -lspirv-cross-core -lstdc++/" \
    "$prefix/lib/pkgconfig/spirv-cross-c.pc" > "$prefix/lib/pkgconfig/spirv-cross-c-shared.pc"  # the name that mpv looks for
  finish spirv-cross
fi
if step shaderc; then
  with_cmake shaderc -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON -DSHADERC_SKIP_COPYRIGHT_CHECK=ON -DSPIRV_SKIP_EXECUTABLES=ON \
    -DSPIRV_SKIP_TESTS=ON -DENABLE_GLSLANG_BINARIES=OFF
  sed 's/^Libs:.*/& -lstdc++/' "$prefix/lib/pkgconfig/shaderc_combined.pc" > "$prefix/lib/pkgconfig/shaderc.pc"
  finish shaderc
fi
if step libplacebo; then
  with_meson libplacebo -Dvulkan=disabled -Dopengl=disabled -Dd3d11=enabled -Dshaderc=enabled -Dglslang=disabled -Dlcms=enabled -Dlibdovi=disabled \
    -Dunwind=disabled -Ddemos=false -Dtests=false
  finish libplacebo
fi
if step ffmpeg; then
  mkdir -p build/ffmpeg
  # Everything that plays; of what writes only pictures for screenshots and sound for a receiver
  (cd build/ffmpeg && ../../src/ffmpeg/configure --arch=x86_64 --target-os=mingw32 --cross-prefix=$host- --pkg-config=pkg-config \
    --pkg-config-flags=--static --prefix="$prefix" --extra-cflags="-I$prefix/include -DICONV_CONST=" --extra-ldflags="-L$prefix/lib" --disable-autodetect \
    --disable-debug --disable-doc --disable-programs --disable-encoders --disable-muxers --enable-encoder=png,mjpeg --enable-muxer=spdif \
    --enable-libdav1d --enable-zlib --enable-iconv --enable-schannel --enable-d3d11va --enable-dxva2 --enable-w32threads > ../ffmpeg.log \
    && make -s -j "$(nproc)" 2>> ../ffmpeg.log && make -s install)
  finish ffmpeg
fi
echo "== mpv"
meson setup --reconfigure build/mpv src/mpv --cross-file cross.ini --buildtype release --prefer-static --wrap-mode nodownload \
  -Dgpl=false -Dlibmpv=false -Dbuild-date=false -Dmanpage-build=disabled -Drife=enabled -Dd3d11=enabled -Dlua=luajit -Dzimg=enabled -Duchardet=enabled \
  -Dlcms2=enabled -Dvulkan=disabled -Dgl=disabled -Djavascript=disabled -Dvapoursynth=disabled -Dlibcurl=disabled \
  > build/mpv.log
ninja -C build/mpv mpv.exe
$host-strip -o "$out/mpv.exe" build/mpv/mpv.exe

# What goes with it: the licenses, and the sources as they were compiled
mkdir -p "$out/licenses"
license() {
  case $1 in
    mpv) echo LICENSE.LGPL Copyright ;;
    ffmpeg) echo COPYING.LGPLv2.1 LICENSE.md ;;
    freetype) echo docs/FTL.TXT ;;
    luajit) echo COPYRIGHT ;;
    libplacebo | lcms2 | spirv-cross | zlib) echo LICENSE ;;
    shaderc) echo LICENSE third_party/LICENSE.glslang third_party/LICENSE.spirv-tools ;;
    win-iconv) echo readme.txt ;;
    *) echo COPYING ;;
  esac
}
awk '!/^#/ {print $1}' "$here/sources.txt" | while read -r name; do
  for file in $(license "$name"); do cp "src/$name/$file" "$out/licenses/$name-$(basename "$file" .txt).txt"; done
done
tar -c --exclude-vcs --exclude='third_party/googletest' --sort=name --owner=root:0 --group=root:0 --mtime=2026-12-23 -C src . \
  -C "$here/.." mpv | xz -T0 -6 > "$out/mpv-sources.tar.xz"
du -h "$out"/mpv*
