#!/usr/bin/env bash
# Tries a phone or tablet that nobody has tried yet: its GPU at every level of 1080p and 4K, from 24 to 60 frames per second, with power and temperature, and the
# Hexagon DSP beside it if it can be used (docs/hexagon.md). No root; nothing stays on the device.
#   test_device.sh pack <build directory for the phone> <model.gguf> <1080p.bin> <4K.bin> <folder>   everything a tester needs, this script included. The clips
#                                                                                                    come from bench/clip.py; 1080p.bin with --lines 480 --blocks 3
#   ./test_device.sh                in that folder, with adb and the device connected and unlocked: 3 minutes with the cable, then 6 without it
# Send back result.txt. Right is `y_db` above 55 in every line with "check".
set -euo pipefail
if [ "${1:-}" = pack ]; then
  mkdir -p "$6"
  cp "$2"/bench "$2"/librife_dsp_v*.so "$0" "$(dirname "$0")"/energy.sh "$(dirname "$0")"/energy.py "$6"
  cp "$3" "$6/model.gguf"
  cp "$4" "$6/1080p.bin"
  cp "$5" "$6/4K.bin"
  exit
fi
cd "$(dirname "$0")"
ADB=${ADB:-adb} DIR=${PHONE_DIR:-/data/local/tmp/rife_test} seconds=20
"$ADB" shell "mkdir -p $DIR"
"$ADB" push bench librife_dsp_v*.so model.gguf 1080p.bin 4K.bin energy.sh "$DIR/" > /dev/null
trap '"$ADB" shell "rm -rf $DIR" || true' EXIT
run() { "$ADB" shell "cd $DIR && ./bench model.gguf $* 2>&1" | grep -v '^{"samples' | tee -a result.txt || true; } # it may stop: what it said is looked at
"$ADB" shell "getprop ro.product.model; getprop ro.soc.model" | tee result.txt

echo "== the GPU" | tee -a result.txt
run 1080p.bin --gpu-only --seconds 1
grep -q '"check"' result.txt || { echo "The GPU cannot be used, see the last line."; exit; }
echo "== the DSP" | tee -a result.txt # generation, on-chip memory, a product of the matrix unit, the picture
run 1080p.bin --untested-dsp --seconds 1
dsp=no
if grep -q '"room": false' result.txt; then
  echo "The DSP has too little memory for this picture." | tee -a result.txt
elif ! grep -q '"used": true' result.txt; then
  echo "The DSP is not one of those that there is a program for, or closed to apps." | tee -a result.txt
elif [ "$(grep -c '"check"' result.txt)" = 1 ]; then
  echo "The DSP cannot be used, see the last line." | tee -a result.txt
else
  dsp=yes
fi

: > cases.txt
add() { echo "$1|./bench model.gguf $2 --play 24 --seconds \$seconds" >> cases.txt; }
for level in 360:3 480:3 720:3 720:4 0:4; do add "1080p_${level/:/_B}_gpu" "1080p.bin --lines ${level%:*} --block ${level#*:} --gpu-only"; done
[ $dsp = no ] || for level in 360:3 480:3; do add "1080p_${level/:/_B}_dsp" "1080p.bin --lines ${level%:*} --block ${level#*:} --untested-dsp"; done
for level in 480:3 720:3 1080:3 1080:4; do add "4K_${level/:/_B}_gpu" "4K.bin --lines ${level%:*} --block ${level#*:} --gpu-only"; done
"$ADB" push cases.txt "$DIR/" > /dev/null
echo "== every level once, which compiles its kernels"
sed 's/^[^|]*|//' cases.txt | while read -r command; do "$ADB" shell "cd $DIR && seconds=0.5 && $command 2>&1" < /dev/null | grep -E 'rror|room|cannot' || true; done
"$ADB" shell "cd $DIR && { PASSES=1 setsid nohup sh ./energy.sh cases.txt $seconds > energy.log 2>&1 < /dev/null & }"
echo "== Unplug the cable now and leave the device alone, its screen stays on. Plug it in again after $(($(wc -l < cases.txt) * (seconds + 4) / 60 + 2)) minutes."
for _ in $(seq 180); do
  sleep 10
  "$ADB" shell "cat $DIR/energy.log" > energy.log 2> /dev/null || continue
  grep -q -E '^(done|error)' energy.log && break
done
cat energy.log >> result.txt
python3 energy.py energy.log 2> /dev/null | tee -a result.txt || echo "for the table: python3 energy.py energy.log, with numpy"
echo "All of it is in $PWD/result.txt"
