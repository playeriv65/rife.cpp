import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/desktop/file_store.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('rife_store'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('whoever reads while the settings are written sees all of the old or all of the new ones', () async {
    final file = File('${folder.path}/panel.json');
    final store = FileStore(file);
    await store.write({'smooth': true});
    var writing = true, read = 0;
    final writes = () async {
      for (var i = 0; i < 200; i++) {
        await store.write({'smooth': true, 'text': 'x' * 20000, 'i': i});
      }
      writing = false;
    }();
    while (writing) {
      try {
        expect(jsonDecode(file.readAsStringSync()), containsPair('smooth', true));
        read++;
      } on PathAccessException {
        // Windows lets nobody open a file at the moment when another one takes its place
      }
      await Future<void>.delayed(Duration.zero);
    }
    await writes;
    expect(read, greaterThan(0));
    expect((await store.read())['i'], 199);
    expect(folder.listSync(), hasLength(1));
  });
}
