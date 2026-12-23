#!/bin/bash
# Uses the packages for Linux on a system that has nothing but them: tools/try_linux.sh <folder with the packages> [<file of Vulkan's driver>]
# With a driver, such as Mesa's for the CPU, Python package, C library and program have to compute the same picture; with none everything has to load and to say
# what is missing.
set -euo pipefail
packages=$(readlink -f "$1") icd=${2:-}
[ -z "$icd" ] || export VK_ICD_FILENAMES=$icd VK_DRIVER_FILES=$icd
work=$(mktemp -d) && cd "$work" && trap 'rm -r "$work"' EXIT
for p in "$packages"/*-linux-x64.tar.gz; do tar -xzf "$p"; done
echo "glibc $(ldd --version | sed -n '1s/.* //p')"

python=$(command -v python3.14 python3.13 python3.12 python3.11 python3.10 | head -1)
"$python" -m venv venv && venv/bin/pip install -q "$packages"/rife_cpp-*-manylinux*.whl pillow
library=$(echo rife.cpp-*-library-linux-x64)
cc "$library/example/between.c" -o between $(PKG_CONFIG_PATH=$library/lib/pkgconfig pkg-config --cflags --libs rife)
rife=$(find . -name rife -type f -perm -u+x | head -1)
plugin=$(find . -name rifecpp.so)
if ldd "$plugin" | grep "not found"; then exit 1; fi
echo "plugin: nothing missing"

if [ -z "$icd" ]; then
  venv/bin/python -c 'import rife; print("Python", rife.loaded().version())'
  { printf 'P6\n160 90\n255\n' && head -c $((160 * 90 * 3)) /dev/zero; } > a.ppm
  if said=$(LD_LIBRARY_PATH=$library/lib ./between "$library/models/rife-4.25.lite-exits.gguf" a.ppm a.ppm c.ppm 2>&1); then exit 1; fi
  grep "^rife_open: " <<< "$said"
  "$rife" actions > /dev/null && echo "rife: starts"
  exit
fi

venv/bin/python - <<'END'
import numpy as np, rife
from PIL import Image
y, x = np.mgrid[:180, :320]
picture = lambda i: np.stack([120 + 80 * np.sin((x - 4 * i) / 9 + c) * np.cos(y / 11) for c in range(3)], -1).astype(np.uint8)
middle = rife.Interpolator()(picture(0), picture(1))
error = abs(middle - picture(0.5).astype(float)).max()
print('Python', rife.devices()[0].name, 'largest error', error)
assert error < 8
for name, p in (('a', picture(0)), ('b', picture(1)), ('middle', middle)):
    Image.fromarray(p).save(name + '.ppm'), Image.fromarray(p).save(name + '.png')
END

LD_LIBRARY_PATH=$library/lib ./between "$library/models/rife-4.25.lite-exits.gguf" a.ppm b.ppm c.ppm
cmp c.ppm middle.ppm && echo "C: the same picture"

"$rife" device.list
"$rife" -0 a.png -1 b.png -o c.png
venv/bin/python -c "from PIL import Image; assert Image.open('c.png').tobytes() == Image.open('middle.png').tobytes()" && echo "rife: the same picture"
mkdir in && cp a.png b.png in/ && "$rife" -v -i in -o out -n 5
