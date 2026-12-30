#!/bin/bash
# Uses the packages for Linux and this processor on a system that has nothing but them: tools/try_linux.sh <folder with the packages> [<file of Vulkan's driver>]
# With a driver, such as Mesa's for the CPU, Python package, C library and program have to compute the same picture; with none everything has to load and to say
# what is missing.
set -euo pipefail
case $(uname -m) in x86_64) system=linux-x64 ;; aarch64) system=linux-arm64 ;; esac
packages=$(readlink -f "$1") tools=$(dirname "$(readlink -f "$0")") icd=${2:-}
[ -z "$icd" ] || export VK_ICD_FILENAMES=$icd VK_DRIVER_FILES=$icd
work=$(mktemp -d) && cd "$work" && trap 'rm -r "$work"' EXIT
for p in "$packages"/*-$system.tar.gz; do tar -xzf "$p"; done
echo "glibc $(ldd --version | sed -n '1s/.* //p')"

python=$(command -v python3.14 python3.13 python3.12 python3.11 python3.10 | head -1)
"$python" -m venv venv && venv/bin/pip install -q "$packages"/rife_cpp-*-manylinux*_"$(uname -m)".whl pillow
library=$(echo rife.cpp-*-library-$system)
cc "$library/example/between.c" -o between $(PKG_CONFIG_PATH=$library/lib/pkgconfig pkg-config --cflags --libs rifecpp) -Wl,-rpath,"$PWD/$library/lib"
rife=$(find . -name rife -type f -perm -u+x | head -1)
plugin=$(find . -name rifecpp.so)
if ldd "$plugin" | grep "not found"; then exit 1; fi
echo "plugin: nothing missing"

if [ -z "$icd" ]; then
  venv/bin/python -c 'import rife; print("Python", rife.loaded().version())'
  { printf 'P6\n160 90\n255\n' && head -c $((160 * 90 * 3)) /dev/zero; } > a.ppm
  if said=$(./between "$library/models/rife-4.25-lite-enhanced-20261223.gguf" a.ppm a.ppm c.ppm 2>&1); then exit 1; fi
  grep "^rife_open: " <<< "$said"
  "$rife" actions > /dev/null && echo "rife: starts"
  exit
fi

venv/bin/python "$tools/try_python.py"

./between "$library/models/rife-4.25-lite-enhanced-20261223.gguf" a.ppm b.ppm c.ppm
cmp c.ppm middle.ppm
echo "C: the same picture"

"$rife" device.list
for one in "0 middle" "-1 processor"; do
  "$rife" -g ${one% *} -0 a.png -1 b.png -o c.png
  venv/bin/python -c "from PIL import Image; assert Image.open('c.png').tobytes() == Image.open('${one#* }.png').tobytes()"
  echo "rife: the same picture, ${one#* }"
done
mkdir in && cp a.png b.png in/ && "$rife" -v -i in -o out -n 5
