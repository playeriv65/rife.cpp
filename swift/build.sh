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

mkdir -p "$out/both" "$out/headers/CRife" # in a folder of its own: Xcode puts the headers of all such libraries of an app into one
lipo -create "$out/macos/librife_static.a" "$out/macos-intel/librife_static.a" -output "$out/both/librife_static.a"
cp include/rife.h "$out/headers/CRife/"
echo 'module CRife { header "rife.h" export * }' > "$out/headers/CRife/module.modulemap"
rm -rf "$out/CRife.xcframework" "$out/CRife.xcframework.zip"
xcodebuild -create-xcframework -output "$out/CRife.xcframework" $(for s in both ios simulator; do echo "-library $out/$s/librife_static.a -headers $out/headers"; done)
cp LICENSE NOTICE "$out/CRife.xcframework/" # the engine carries the work that they name
(cd "$out" && zip -qrX CRife.xcframework.zip CRife.xcframework)
swift package compute-checksum "$out/CRife.xcframework.zip"
