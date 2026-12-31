#!/bin/bash
# Uses program and Python package for Windows as they are in the release: tools/try_windows.sh <folder with the packages> <windows-x64 or windows-arm64>
# On the first device of Vulkan both have to compute the same picture, close to the right one.
set -euo pipefail
packages=$(readlink -f "$1") system=${2:?system} tools=$(dirname "$(readlink -f "$0")")
wheel=win_amd64 && [ "$system" = windows-x64 ] || wheel=win_arm64
work=$(mktemp -d) && cd "$work" && trap 'cd / && rm -rf "$work"' EXIT
7z x -y "$packages"/rife.cpp-*-program-"$system".zip > /dev/null
rife=$PWD/rife.cpp-program-$system/rife.exe
"$rife" actions > /dev/null && echo "rife: starts"

python -m venv venv && venv/Scripts/python -m pip install -q "$packages"/rife_cpp-*-"$wheel".whl pillow
venv/Scripts/python "$tools/try_python.py"
"$rife" device.list
for one in "0 middle" "-1 processor"; do
  "$rife" -g ${one% *} -0 a.png -1 b.png -o c.png
  venv/Scripts/python -c "from PIL import Image; assert Image.open('c.png').tobytes() == Image.open('${one#* }.png').tobytes()"
  echo "rife: the same picture, ${one#* }"
done
mkdir in && cp a.png b.png in/ && "$rife" -v -i in -o out -n 5 && ls out
