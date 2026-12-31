#!/bin/bash
# What the packages for Apple's systems are made of, on a Mac with Xcode, cmake and ninja: tools/apple.sh <out> makes <out>/native-<system>/native.tar for
# tools/package.py. macos-arm64: program and library; ios: the library for iPhones and the simulator
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1" && out=$(cd "$1" && pwd)

build() { # <name> <options of cmake>: installs into <out>/<name>/native
  cmake -S . -B "$out/$1/build" -G Ninja "${@:2}" > /dev/null
  cmake --build "$out/$1/build"
  cmake --install "$out/$1/build" --component library --strip --prefix "$out/$1/native/library" > /dev/null
}
pack() { # <system>
  mkdir -p "$out/native-$1" && tar -cf "$out/native-$1/native.tar" -C "$out/$1" native
}

build macos-arm64 -DCMAKE_OSX_ARCHITECTURES=arm64
cmake --install "$out/macos-arm64/build" --component program --strip --prefix "$out/macos-arm64/native/program" > /dev/null
pack macos-arm64

for sdk in iphoneos iphonesimulator; do
  build "$sdk" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DRIFE_CLI=OFF
  library=$out/ios/native/library/$sdk
  mkdir -p "$library"
  cp -L "$out/$sdk/native/library/lib/librife.dylib" "$library/"
  install_name_tool -id @rpath/librife.dylib "$library/librife.dylib"
  codesign --force --sign - "$library/librife.dylib"
done
cp -R "$out/iphoneos/native/library/include" "$out/ios/native/library/"
pack ios
