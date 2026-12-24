import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/android/licenses.dart';
import 'package:rife_panel/src/desktop/folders.dart';

void main() {
  test('every license of the package is in the list, under the name of its part', () async {
    final folder = Directory.systemTemp.createTempSync('kit');
    addTearDown(() => folder.deleteSync(recursive: true));
    Directory(p.join(folder.path, 'licenses')).createSync();
    for (final name in ['mpv-LICENSE.LGPL', 'ffmpeg-COPYING.LGPLv3', 'ffmpeg-COPYING.GPLv3']) {
      File(p.join(folder.path, 'licenses', '$name.txt')).writeAsStringSync('Text of $name');
    }
    final all = await licensesOf(Folders(program: folder.path, settings: '', cache: '')).toList();
    expect([for (final entry in all) entry.packages.single], ['ffmpeg', 'ffmpeg', 'mpv']);
    expect(all.last.paragraphs.single.text, 'Text of mpv-LICENSE.LGPL');
  });
}
