#!/usr/bin/env bash
# bench as an app for iPhones, on a Mac: build.sh <build directory> <model.gguf> <folder with 720.bin 480.bin 360.bin> <out>
# Makes <out>/Payload/rifetest.app and, of a build for devices, <out>/rife-test.ipa. That is not signed: whoever installs it signs it with an own Apple ID.
# Build directory: cmake -S . -B <directory> -DRIFE_BENCH=ON -DRIFE_CLI=OFF -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0, for the simulator also
# -DCMAKE_OSX_SYSROOT=iphonesimulator. Clips: ../clip.py --lines 720 --blocks 4 3 and so on
set -euo pipefail
build=$1 model=$2 clips=$3 here=$(cd "$(dirname "$0")" && pwd)
root=$here/../.. metal=$here/../../src/engine/metal
mkdir -p "$4" && out=$(cd "$4" && pwd) && app=$out/Payload/rifetest.app
rm -rf "$out/Payload" "$out/rife-test.ipa" && mkdir -p "$app"
platform=iPhoneOS
if vtool -show-build "$build/rifetest" | grep -q SIMULATOR; then platform=iPhoneSimulator; fi
version=$(sed -n 's/^#define RIFE_VERSION_[A-Z]* //p' "$root/include/rife.h" | paste -sd. -)
sed -e "s/@VERSION@/$version/" -e "s/@BUILD@/$(git -C "$root" rev-list --count HEAD)/" -e "s/@PLATFORM@/$platform/" "$here/Info.plist" > "$app/Info.plist"
plutil -convert binary1 "$app/Info.plist"
strip -x "$build/rifetest" -o "$app/rifetest"
cp "$model" "$app/model.gguf"
cp "$clips"/*.bin "$app/"
cp "$root/LICENSE" "$root/NOTICE" "$app/"
# conv.metal and encoder.metal with their headers as one text, for kernels that are compiled on the phone
cat "$metal"/{kernel_args.h,matrix.h,conv.metal,encoder.metal} | grep -vE '^#(pragma once|include ")' > "$app/kernels.metal"
for scale in 2 3; do sips -s format png -z $((60 * scale)) $((60 * scale)) "$root/app/windows/runner/resources/app_icon.ico" --out "$app/icon@${scale}x.png" > /dev/null; done
if [ $platform = iPhoneOS ]; then (cd "$out" && zip -qr rife-test.ipa Payload); fi
