#!/bin/bash
# Uses program, C library and Python package for macOS as they are in the release, on a Mac with an Apple processor: tools/try_mac.sh <folder with the packages> [vulkan]
# All three have to compute the same picture, the one of PyTorch. With `vulkan` also the engine for Vulkan, for which a driver has to be installed (docs/metal.md).
set -euo pipefail
packages=$(cd "$1" && pwd) tools=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d) && cd "$work" && trap 'cd / && rm -rf "$work"' EXIT
for p in "$packages"/rife.cpp-*-{program,library}-macos-arm64.tar.gz; do tar -xzf "$p"; done

# Python 3.13, as torch has no wheels for every newer one
uv venv -q --seed --python 3.13 venv && venv/bin/pip install -q "$packages"/rife_cpp-*-macosx_*_arm64.whl # the package and what it asks for, nothing else
venv/bin/python -c 'import rife; print("rife.cpp", rife.loaded().version(), [d.name for d in rife.devices()])'
venv/bin/pip install -q torch==2.13.0 gguf==0.19.0 pillow==12.0.0
library=$PWD/rife.cpp-library-macos-arm64
venv/bin/python "$tools/try_mac.py" "$library/models/rife-4.25-lite-enhanced.gguf" "${@:2}"

cmake -S "$library/example" -B example -DCMAKE_PREFIX_PATH="$library" > /dev/null && cmake --build example > /dev/null
example/between "$library/models/rife-4.25-lite-enhanced.gguf" a.ppm b.ppm c.ppm && cmp c.ppm middle.ppm
echo "C: the same picture"

rife=./rife.cpp-program-macos-arm64/rife
otool -L "$rife"
for backend in metal "${@:2}"; do
  "$rife" device.list backend=$backend
done
"$rife" -0 a.png -1 b.png -o c.png && venv/bin/python -c "from PIL import Image; assert Image.open('c.png').tobytes() == Image.open('middle.png').tobytes()"
echo "rife: the same picture"
