/// The release of rife.cpp whose libraries the build hook takes.
const version = '0.2.2';

/// File name, SHA-256 (sha256sum.txt of the release) and the library in it, by target.
const archives = {
  'linux_arm64': (
    'rife.cpp-$version-library-linux-arm64.tar.gz',
    '445245c8d5e4c4c588cfc99309aeddfeb15968da7ea094318081f8a55f22b496',
    'lib/librife.so.0.2',
  ),
  'linux_x64': (
    'rife.cpp-$version-library-linux-x64.tar.gz',
    '617a988addd5e7d4e4c7f218cc66aceebccd5e39d9c28c341db72bbc2ac4aa06',
    'lib/librife.so.0.2',
  ),
  'windows_x64': (
    'rife.cpp-$version-library-windows-x64.zip',
    'feee80816589e4acf9fc7f768b8639b1ed4fb62040778be6687d28218ee4fa7c',
    'bin/rife.dll',
  ),
};
