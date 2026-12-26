import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/shared_work.dart';

void main() {
  test('a window knows what the others take of the GPU now', () async {
    final folder = Directory.systemTemp.createTempSync('rife-kit-work');
    addTearDown(() => folder.deleteSync(recursive: true));
    final [one, two, three] = [
      for (final name in ['1', '2', '3']) SharedWork(folder.path, name),
    ];
    one.tell(0.6);
    expect(await one.others(), 0);
    two.tell(0.5);
    three.tell(0.25);
    expect(await one.others(), 0.75);
    File(p.join(folder.path, '3.busy')).setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 1)));
    expect(await one.others(), 0.5);
    two.dispose();
    expect(await one.others(), 0);
    expect(await two.others(), 0.6);
  });
}
