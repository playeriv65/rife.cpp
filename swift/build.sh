#!/bin/bash
# The engine for Package.swift, on a Mac with Xcode, cmake and ninja: swift/build.sh <out> makes <out>/CRife.xcframework and its zip, and prints the checksum of that
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1" && out=$(cd "$1" && pwd)
slice() { # <name> <options of cmake>
  cmake -S . -B "$out/$1" -G Ninja -DRIFE_CLI=OFF "${@:2}" > /dev/null
  cmake --build "$out/$1" --target rife_static
}
slice macos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
slice macos-intel -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=x86_64 -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
ios=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0)
slice ios "${ios[@]}"
slice simulator "${ios[@]}" -DCMAKE_OSX_SYSROOT=iphonesimulator
target="-target arm64-apple-ios16.0-macabi" # Mac Catalyst
slice catalyst -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET= -DRIFE_VULKAN=OFF -DCMAKE_C_FLAGS="$target" \
  -DCMAKE_CXX_FLAGS="$target" -DCMAKE_OBJCXX_FLAGS="$target"
for system in tvOS:appletvos:appletvsimulator:16.0 visionOS:xros:xrsimulator:1.0; do
  IFS=: read -r name device simulator oldest <<< "$system"
  for sdk in "$device" "$simulator"; do
    slice "$sdk" -DCMAKE_SYSTEM_NAME="$name" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_DEPLOYMENT_TARGET="$oldest"
  done
done

mkdir -p "$out/headers/CRife" # in a folder of its own: Xcode puts the headers of all such libraries of an app into one
mkdir -p "$out/both"
lipo -create "$out/macos/librife_static.a" "$out/macos-intel/librife_static.a" -output "$out/both/librife_static.a"
cp include/rife.h "$out/headers/CRife/"
echo 'module CRife { header "rife.h" export * }' > "$out/headers/CRife/module.modulemap"
rm -rf "$out/CRife.xcframework" "$out/CRife.xcframework.zip"
xcodebuild -create-xcframework -output "$out/CRife.xcframework" $(for s in both ios simulator catalyst appletvos appletvsimulator xros xrsimulator; do echo "-library $out/$s/librife_static.a -headers $out/headers"; done)
cp LICENSE NOTICE "$out/CRife.xcframework/" # the engine carries the work that they name
(cd "$out" && zip -qrX CRife.xcframework.zip CRife.xcframework)
swift package compute-checksum "$out/CRife.xcframework.zip"
