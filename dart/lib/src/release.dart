/// The release of rife.cpp whose libraries the build hook takes.
const version = '0.2.3';

/// File name, SHA-256 (sha256sum.txt of the release) and the library in it, by target.
const archives = {
  'android_arm64': (
    'rife.cpp-$version-program-android-arm64.tar.gz',
    'c1b26e55fbe88b6d7828a4e81418180ae65213b83d01a9b93275e3e9d6195532',
    'lib/librife.so',
  ),
  'linux_arm64': (
    'rife.cpp-$version-library-linux-arm64.tar.gz',
    'b0aac7c1408e3933913921416bfbc1d545c653f8392e6beaabc50b11b9ea31b2',
    'lib/librife.so.0.2',
  ),
  'linux_x64': (
    'rife.cpp-$version-library-linux-x64.tar.gz',
    'ed9de488e3d92af0a5fe47ea2bc8496a2e610a4a4a6d4839cabaa3da174f02b9',
    'lib/librife.so.0.2',
  ),
  'windows_x64': (
    'rife.cpp-$version-library-windows-x64.zip',
    '3f34d1216f2388283f741e44b151224b374bfae7866f012efb6983b2bcce159a',
    'bin/rife.dll',
  ),
};
