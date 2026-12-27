# Shared by build_windows.sh, build_android.sh and build_macos.sh, which set $here (this folder) and run in the work folder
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
patch_mpv() {
  [ -e src/mpv/video/filter/rife.h ] && return
  git -C src/mpv apply "$here"/patches/*.patch
  cp "$here/../../include/rife.h" src/mpv/video/filter/
}
step() { echo "== $1"; [ -e "build/$1.done" ] && return 1 || return 0; }
finish() { touch "build/$1.done"; }

license() {
  case $1 in
    mpv) echo LICENSE.LGPL Copyright ;;
    ffmpeg) echo COPYING.LGPLv2.1 LICENSE.md ;;
    freetype) echo docs/FTL.TXT ;;
    luajit) echo COPYRIGHT ;;
    libplacebo | lcms2 | mbedtls | moltenvk | spirv-cross | zlib) echo LICENSE ;;
    shaderc) echo LICENSE third_party/LICENSE.glslang third_party/LICENSE.spirv-tools ;;
    win-iconv) echo readme.txt ;;
    *) echo COPYING ;;
  esac
}
# What goes with the program: the licenses, and the sources as they were compiled. pack_sources <output folder> <names>
pack_sources() {
  local out=$1 name file
  shift
  mkdir -p "$out/licenses"
  for name in "$@"; do
    for file in $(license "$name"); do cp "src/$name/$file" "$out/licenses/$name-$(basename "$file" .txt).txt"; done
  done
  "$(command -v gtar || echo tar)" -c --exclude-vcs --exclude='third_party/googletest' --sort=name --owner=root:0 --group=root:0 --mtime=2026-12-23 -C "$PWD/src" "$@" \
    -C "$here/.." mpv | xz -T0 -6 > "$out/mpv-sources.tar.xz"
}
