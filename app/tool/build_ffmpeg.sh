#!/bin/bash
# Builds ffmpeg and ffprobe that ship with the panel for Windows, on Linux with MinGW:
#   apt-get install cmake g++-mingw-w64-x86-64-posix libz-mingw-w64-dev meson nasm
#   tool/build_ffmpeg.sh <work folder> <output folder>
#
# LGPL 2.1: no GPL parts, so no x264 and x265; H.264, HEVC and AV1 are encoded by the hardware (NVIDIA, AMD, Intel) or by
# Windows (Media Foundation, which has a software encoder for H.264, 8 bits only). ProRes is ffmpeg's own: for editing, and for
# 10 bits where no hardware takes them. All of ffmpeg's own decoders and demuxers are in,
# encoders, muxers and filters only as far as `rife` needs them (cli/media.cpp, cli/interpolate.cpp). dav1d decodes AV1.
set -euo pipefail

ffmpeg=9.1
dav1d=1.5.4
nv_codec_headers=n13.1.15.0
amf=v1.5.3
libvpl=v2.17.0

mkdir -p "$1" "$2"
work=$(realpath "$1") out=$(realpath "$2") prefix=$(realpath "$1")/prefix
host=x86_64-w64-mingw32
cd "$work"

fetch() { [ -d "$1" ] || git clone -q --depth 1 -c advice.detachedHead=false -b "$2" "$3" "$1"; }
fetch ffmpeg "n$ffmpeg" https://github.com/FFmpeg/FFmpeg
fetch dav1d "$dav1d" https://code.videolan.org/videolan/dav1d.git
fetch nv-codec-headers "$nv_codec_headers" https://github.com/FFmpeg/nv-codec-headers
fetch AMF "$amf" https://github.com/GPUOpen-LibrariesAndSDKs/AMF
fetch libvpl "$libvpl" https://github.com/intel/libvpl

make -s -C nv-codec-headers PREFIX="$prefix" install
mkdir -p "$prefix/include/AMF"
cp -r AMF/amf/public/include/* "$prefix/include/AMF/"

cat > mingw.ini <<INI
[binaries]
c = '$host-gcc-posix'
ar = '$host-gcc-ar-posix'
strip = '$host-strip'
windres = '$host-windres'
[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
INI
meson setup --reconfigure dav1d-build dav1d --cross-file mingw.ini --prefix "$prefix" --libdir lib --buildtype release \
  --default-library static -Denable_tools=false -Denable_tests=false
meson install -C dav1d-build --quiet

cmake -S libvpl -B libvpl-build -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=x86_64 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=$host-gcc-posix -DCMAKE_CXX_COMPILER=$host-g++-posix -DCMAKE_RC_COMPILER=$host-windres \
  -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF -DBUILD_EXAMPLES=OFF -DINSTALL_EXAMPLES=OFF
cmake --build libvpl-build --parallel --target install > /dev/null

mkdir -p ffmpeg-build
cd ffmpeg-build
join() { local IFS=,; echo "$*"; }
PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" ../ffmpeg/configure \
  --arch=x86_64 --target-os=mingw32 --cross-prefix=$host- --cc=$host-gcc-posix --pkg-config=pkg-config --pkg-config-flags=--static \
  --extra-cflags="-I$prefix/include" --extra-ldflags=-static --extra-libs=-lstdc++ \
  --enable-shared --disable-static --disable-autodetect --disable-debug --disable-doc --disable-ffplay --disable-network --disable-devices \
  --disable-encoders --disable-muxers --disable-filters --disable-protocols \
  --enable-zlib --enable-libdav1d --enable-libvpl --enable-ffnvcodec --enable-nvenc --enable-amf --enable-mediafoundation --enable-d3d11va \
  --enable-protocol=file,pipe --enable-indev=lavfi \
  --enable-encoder="$(join {h264,hevc,av1}_{nvenc,amf,qsv,mf} prores_ks aac pcm_s16le pcm_s24le png rawvideo wrapped_avframe mov_text srt ass)" \
  --enable-muxer=mp4,mov,matroska,nut,yuv4mpegpipe,rawvideo,image2,image2pipe,null \
  --enable-filter="$(join color scale format setsar showinfo fps setpts asetpts trim atrim atempo aresample aformat null anull \
    transpose hflip vflip rotate crop pad bwdif hwdownload)"
make -s -j"$(nproc)"
cp ffmpeg.exe ffprobe.exe */*-[0-9]*.dll "$out/"
$host-strip "$out"/*.dll
cp ../ffmpeg/COPYING.LGPLv2.1 "$out/ffmpeg-license.txt"
cp ../dav1d/COPYING "$out/dav1d-license.txt"
cp ../libvpl/LICENSE "$out/libvpl-license.txt"
