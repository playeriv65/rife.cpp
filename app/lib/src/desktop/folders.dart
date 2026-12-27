import 'dart:io';

import 'package:path/path.dart' as p;

/// Where this program is, and where it and the programs that it starts may write.
class Folders {
  /// The folder of this program.
  final String program;
  final String settings;
  final String cache;

  /// For the programs that it starts.
  final Map<String, String> environment;
  final String? _pictures;
  const Folders({
    required this.program,
    required this.settings,
    required this.cache,
    this.environment = const {},
    this._pictures,
  });

  /// The folders that the system has for this. If there is a folder `user` beside the program, as in the packed one for
  /// Windows, everything stays in that: a copy of the program takes its settings along and leaves nothing behind.
  factory Folders.find() {
    if (Platform.isMacOS) {
      return Folders.mac(Platform.environment['HOME']!, File(Platform.resolvedExecutable).parent.parent.path);
    }
    final program = File(Platform.resolvedExecutable).parent.path;
    final user = p.join(program, 'user');
    if (Directory(user).existsSync()) {
      return Folders(
        program: program,
        settings: user,
        cache: p.join(user, 'cache'),
        environment: {
          for (final name in Platform.isWindows ? const ['APPDATA', 'LOCALAPPDATA'] : const ['XDG_CACHE_HOME'])
            name: p.join(user, 'cache'),
        },
      );
    }
    final system = Platform.environment;
    String folder(String windows, String linux, String home) => Platform.isWindows
        ? p.join(system[windows]!, 'RIFE Kit')
        : p.join(system[linux] ?? p.join(system['HOME']!, home), 'rife-kit');
    return Folders(
      program: program,
      settings: folder('APPDATA', 'XDG_CONFIG_HOME', '.config'),
      cache: folder('LOCALAPPDATA', 'XDG_CACHE_HOME', '.cache'),
    );
  }

  /// On a Mac what belongs to the program is in its bundle, whose folder [contents] is, and nobody may write there.
  factory Folders.mac(String home, String contents) {
    final caches = p.join(home, 'Library', 'Caches');
    return Folders(
      program: p.join(contents, 'Resources'),
      settings: p.join(home, 'Library', 'Application Support', 'RIFE Kit'),
      cache: p.join(caches, 'RIFE Kit'),
      environment: {'XDG_CACHE_HOME': caches}, // without it `rife` takes ~/.cache, as on Linux
    );
  }

  /// Where pictures of the video are saved: the system's folder for pictures, where a person looks for them.
  String get pictures {
    if (_pictures case final pictures?) return pictures;
    final home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? program;
    final pictures = p.join(home, 'Pictures');
    return Directory(pictures).existsSync() ? pictures : home;
  }

  /// Where the program `rife` keeps what the driver has compiled. The player uses the same, so that the speed test spares the first video the wait.
  String get kernels =>
      p.join(environment[Platform.isWindows ? 'LOCALAPPDATA' : 'XDG_CACHE_HOME'] ?? p.dirname(cache), 'rife.cpp');

  /// The demo beside other methods, computed.
  String get comparisons => p.join(cache, 'comparisons');

  /// A short film that shows what new frames do.
  String get demo => p.join(program, 'demo', 'tears-of-steel.mp4');

  /// The program [name] in a [folder] beside this one, which stays the only one that a person sees.
  String tool(String name, String folder) => p.join(program, folder, Platform.isWindows ? '$name.exe' : name);
}
