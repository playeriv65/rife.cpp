#!/usr/bin/env bash
# bench as tests for a device farm, on a Mac with xcodegen: tests.sh <build directory> <out of build.sh> <out>
# Makes <out>/rife-test.zip of a build for devices: Debug-iphoneos and the .xctestrun, as Firebase Test Lab takes it. Of a build for the simulator only the folder.
# The signature is ad hoc, codesign's identity "-", which needs no account: a device farm signs again
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
BUILD=$(cd "$1" && pwd) && export BUILD
made=$(cd "$2/Payload/rifetest.app" && pwd)
rm -rf "$3" && mkdir -p "$3" && out=$(cd "$3" && pwd)
cp -R "$made" "$out/made" # Xcode would copy a folder named .app as a whole
cp "$here"/{app.h,app.mm,tests.mm,tests.yml} "$out/" # xcodegen looks for everything beside the project
sdk=iphoneos
if vtool -show-build "$out/made/rifetest" | grep -q SIMULATOR; then sdk=iphonesimulator; fi
xcodegen generate -q --spec "$out/tests.yml" --project "$out"
xcodebuild build-for-testing -quiet -project "$out/rifetest.xcodeproj" -scheme tests -sdk $sdk -destination "generic/platform=iOS$([ $sdk = iphoneos ] || echo ' Simulator')" \
  -derivedDataPath "$out/derived"
products=$out/derived/Build/Products
app=$products/Debug-$sdk/rifetest.app
cp "$out/made/kernels.metal" "$app/"
rm -rf "$app"/PlugIns/*.dSYM
# Without the checkers that Xcode loads into what it tests, which take time, and with all attachments
settings=$(echo "$products"/*.xctestrun)
edit() { /usr/libexec/PlistBuddy -c "$1" "$settings"; }
for name in DYLD_INSERT_LIBRARIES PERFC_ENABLE_EXTENDED_DIAGNOSTIC_FORMAT PERFC_ENABLE_PROFILE_MODE PERFC_RESET_INSERT_LIBRARIES SQLITE_ENABLE_THREAD_ASSERTIONS; do
  edit "Delete :tests:EnvironmentVariables:$name" || true
done
edit "Add :tests:EnvironmentVariables:MTL_DEBUG_LAYER string 0"
edit "Set :tests:TestingEnvironmentVariables:DYLD_INSERT_LIBRARIES __TESTHOST__/Frameworks/libXCTestBundleInject.dylib"
edit "Set :tests:UserAttachmentLifetime keepAlways"
for part in "$app"/Frameworks/* "$app"/PlugIns/*.xctest/Frameworks/* "$app"/PlugIns/*.xctest; do
  if [ -e "$part" ]; then codesign -f -s - "$part"; fi
done
if [ $sdk = iphonesimulator ]; then
  codesign -f -s - "$app"
else
  /usr/libexec/PlistBuddy -c 'Add :get-task-allow bool true' "$out/debug.plist" > /dev/null # as Xcode signs what is to be tested; a Mac starts no such program
  codesign -f -s - --entitlements "$out/debug.plist" "$app"
  codesign --verify --deep --strict --verbose "$app"
  rm -f "$out/rife-test.zip" && (cd "$products" && zip -qry "$out/rife-test.zip" Debug-iphoneos/rifetest.app ./*.xctestrun)
fi
