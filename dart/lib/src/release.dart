/// The release of rife.cpp whose libraries the build hook takes.
const version = '0.2.1';

/// File name, SHA-256 (sha256sum.txt of the release) and the library in it, by target.
const archives = {
  'linux_arm64': (
    'rife.cpp-$version-library-linux-arm64.tar.gz',
    '2086e063cfc502e750ee189ce3e5f2a9d6ff4e353a71ce6e355a2dea8cd98365',
    'lib/librife.so.$version',
  ),
  'linux_x64': (
    'rife.cpp-$version-library-linux-x64.tar.gz',
    'ee0270abc770e4b4a3223f097fad8ea1248b3f444cc2d633c1c2f729a86fa997',
    'lib/librife.so.$version',
  ),
  'windows_x64': (
    'rife.cpp-$version-library-windows-x64.zip',
    '8671439448746a6cc7f42d36e6c5ba837412aca268d31d87a9bcc22b3307af0a',
    'bin/rife.dll',
  ),
};
