import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/comparison_folder.dart';

void main() {
  late Directory folder;
  late ComparisonFolder store;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('rife-kit-comparisons');
    addTearDown(() => folder.deleteSync(recursive: true));
    store = ComparisonFolder(p.join(folder.path, 'all'));
  });
  List<String> files() => [
    for (final entry in folder.listSync(recursive: true))
      if (entry is File) p.basename(entry.path),
  ]..sort();

  test('what was computed is found again, as long as the set is the same', () async {
    expect(await store.find('one', 'dis.mp4'), isNull);
    final output = File(store.output('one', 'dis.mp4'))..writeAsStringSync('x'); // its folder is there
    expect(await store.find('one', 'dis.mp4'), output.path);
    expect(await store.find('one', 'memc.mp4'), isNull);
    expect(files(), ['dis.mp4']);
    expect(await store.find('two', 'dis.mp4'), isNull);
    expect(files(), isEmpty);
  });

  test('what a crash left half done is deleted, what another window writes is not', () async {
    await store.find('one', 'dis.mp4');
    File(store.output('one', 'dis.part.mp4'))
      ..writeAsStringSync('x')
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));
    File(store.output('one', 'memc.part.mp4')).writeAsStringSync('x');
    expect(await store.find('one', 'dis.mp4'), isNull);
    expect(files(), ['memc.part.mp4']);
  });
}
