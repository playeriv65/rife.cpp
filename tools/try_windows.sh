#!/bin/bash
# Uses program and Python package for Windows as they are in the release: tools/try_windows.sh <folder with the packages> <folder with bin/vulkan-1.dll and Mesa's Vulkan for the CPU>
# Both have to compute the same picture, close to the right one.
set -euo pipefail
packages=$(readlink -f "$1") vulkan=$(readlink -f "$2") tools=$(dirname "$(readlink -f "$0")")
work=$(mktemp -d) && cd "$work" && trap 'cd / && rm -rf "$work"' EXIT
7z x -y "$packages"/rife.cpp-*-program-windows-x64.zip > /dev/null
rife=$(echo "$PWD"/rife.cpp-*/rife.exe)
"$rife" actions > /dev/null && echo "rife: starts"

export PATH=$vulkan/bin:$PATH
VK_DRIVER_FILES=$(cygpath -w "$(ls "$vulkan"/share/vulkan/icd.d/lvp_icd*.json)")
export VK_DRIVER_FILES VK_ICD_FILENAMES=$VK_DRIVER_FILES
python -m venv venv && venv/Scripts/python -m pip install -q "$packages"/rife_cpp-*-win_amd64.whl pillow
venv/Scripts/python "$tools/try_python.py"
"$rife" device.list
"$rife" -0 a.png -1 b.png -o c.png
venv/Scripts/python -c "from PIL import Image; assert Image.open('c.png').tobytes() == Image.open('middle.png').tobytes()" && echo "rife: the same picture"
mkdir in && cp a.png b.png in/ && "$rife" -v -i in -o out -n 5 && ls out
