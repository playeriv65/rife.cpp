#!/usr/bin/env bash
# Tries the Hexagon DSP of a phone that nobody has tried yet (docs/hexagon.md). No root; nothing stays on the phone.
#   test_dsp.sh pack <build directory for the phone> <model.gguf> <clip.bin> <folder>   everything a tester needs, this script included
#   ./test_dsp.sh                                                                        in that folder, with adb and the phone connected: takes two minutes
# The first run compiles kernels. Send back what it prints: right is `y_db` above 55 in every line with "check", and "late": 0.
set -euo pipefail
if [ "${1:-}" = pack ]; then
  mkdir -p "$5"
  cp "$2"/bench "$2"/librife_dsp_v*.so "$0" "$5"
  cp "$3" "$5/model.gguf"
  cp "$4" "$5/clip.bin"
  exit
fi
cd "$(dirname "$0")"
ADB=${ADB:-adb} DIR=${PHONE_DIR:-/data/local/tmp/rife_dsp_test}
"$ADB" shell "mkdir -p $DIR"
"$ADB" push bench librife_dsp_v*.so model.gguf clip.bin "$DIR/" > /dev/null
"$ADB" shell "getprop ro.product.model; getprop ro.soc.model; cd $DIR
  ./bench model.gguf clip.bin --untested-dsp --seconds 3 2>&1
  ./bench model.gguf clip.bin --untested-dsp --play 24 --seconds 30 2>&1
  echo; echo the GPU alone; ./bench model.gguf clip.bin --gpu-only --play 24 --seconds 10 2>&1" | grep -v '^{"samples' | tee result.txt
"$ADB" shell "rm -rf $DIR"
echo "in $PWD/result.txt"
