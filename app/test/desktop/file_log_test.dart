import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/file_log.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('log'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('the folder stays small, and the newest lines are there', () {
    final log = FileLog(folder.path, most: 1000);
    for (var i = 0; i < 500; i++) {
      log.add('line $i 画面\n');
    }
    final files = folder.listSync().whereType<File>();
    expect(files.fold(0, (sum, file) => sum + file.lengthSync()), lessThan(2100));
    expect(log.read(), endsWith('line 498 画面\nline 499 画面\n'));
    expect(log.read().length, greaterThan(900));
    log.close();
  });

  test('another window is noticed, one that crashed is not', () async {
    final log = FileLog(folder.path)..add('x\n');
    expect(log.shared, isFalse);
    // A lock counts between processes
    final dart = p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', Platform.isWindows ? 'dart.bat' : 'dart');
    final other = await Process.run(dart, [p.join('test', 'support', 'locked.dart'), p.join(folder.path, 'open')]);
    expect(other.stdout, contains('locked'));
    log.close();
    final next = FileLog(folder.path);
    expect(next.shared, isFalse);
    next.close();
  });

  test('a folder that cannot be written stops nothing', () {
    final file = File(p.join(folder.path, 'file'))..createSync();
    final log = FileLog(p.join(file.path, 'logs'))..add('x');
    expect(log.read(), '');
  });
}
