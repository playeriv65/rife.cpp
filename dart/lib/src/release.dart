/// The release of rife.cpp whose libraries the build hook takes.
const version = '0.2.4';

/// File name, SHA-256 (sha256sum.txt of the release) and the library in it, by target.
const archives = {
  'android_arm64': (
    'rife.cpp-$version-program-android-arm64.tar.gz',
    '42907b03f6c7354b82300718dc8c8e4ea01c2667ea83c3bd806b588f7f5fd57a',
    'lib/librife.so',
  ),
  'ios_arm64': (
    'rife.cpp-$version-library-ios.tar.gz',
    'b0ae2f5eea94cab866fc06250e9c0f2961551657fba21bd1ad432a71af85989b',
    'iphoneos/librife.dylib',
  ),
  'ios_arm64_simulator': (
    'rife.cpp-$version-library-ios.tar.gz',
    'b0ae2f5eea94cab866fc06250e9c0f2961551657fba21bd1ad432a71af85989b',
    'iphonesimulator/librife.dylib',
  ),
  'linux_arm64': (
    'rife.cpp-$version-library-linux-arm64.tar.gz',
    '8f587f6532ce1b01fe66d254d7925b7f340f9c97235b499df058660b1b180f7e',
    'lib/librife.so.0.2',
  ),
  'linux_x64': (
    'rife.cpp-$version-library-linux-x64.tar.gz',
    'a178c1bfaa86060167428b4eb5b38e836bd044931b34b30e1c7ed21f091bcf24',
    'lib/librife.so.0.2',
  ),
  'macos_arm64': (
    'rife.cpp-$version-library-macos-arm64.tar.gz',
    'aa2722f95dc34d1126c77a277643b393e48df6c6be6905ed12da5b82dcf92079',
    'lib/librife.0.2.dylib',
  ),
  'windows_arm64': (
    'rife.cpp-$version-library-windows-arm64.zip',
    'c8dd5fa3d18d5da1776508a64ede427bac7284a3341e8a9576cd806eb9a3305d',
    'bin/rife.dll',
  ),
  'windows_x64': (
    'rife.cpp-$version-library-windows-x64.zip',
    '9e06e2fb3832ba748ba5a6444a3e8535647c1885da8cebc90c98b18b5629351c',
    'bin/rife.dll',
  ),
};
