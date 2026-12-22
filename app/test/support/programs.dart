import 'dart:io';

import 'package:path/path.dart' as p;

/// The stand-in of `rife` as a program, compiled into build/.
Future<String> fakeRife() async {
  final dart = p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', Platform.isWindows ? 'dart.bat' : 'dart');
  final source = p.join(Directory.current.path, 'test', 'support', 'fake_rife.dart');
  final program = p.join(Directory.current.path, 'build', 'test', Platform.isWindows ? 'rife.exe' : 'rife');
  Directory(p.dirname(program)).createSync(recursive: true);
  await _run(dart, ['compile', 'exe', source, '-o', program]);
  return program;
}

Future<void> _run(String program, List<String> args) async {
  final result = await Process.run(program, args);
  if (result.exitCode != 0) throw StateError('$program: ${result.stdout}${result.stderr}');
}
