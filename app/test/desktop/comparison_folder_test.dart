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
    expect(await store.find('one', 'dis'), isNull);
    final output = File(store.output('one', 'dis'))..writeAsStringSync('x'); // its folder is there
    expect(await store.find('one', 'dis'), output.path);
    expect(await store.find('one', 'memc'), isNull);
    expect(files(), ['dis.mkv']);
    expect(await store.find('two', 'dis'), isNull);
    expect(files(), isEmpty);
  });

  test('what a crash left half done is deleted, what another window writes is not', () async {
    await store.find('one', 'dis');
    File(await store.growing('one', 'dis') as String)
      ..writeAsStringSync('x')
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));
    File(await store.growing('one', 'memc') as String).writeAsStringSync('x');
    expect(await store.find('one', 'dis'), isNull);
    expect(files(), ['memc.part.mkv']);
  });

  test('the oldest ones make room for a new one', () async {
    final small = ComparisonFolder(p.join(folder.path, 'all'), room: 25);
    await small.find('one', 'a');
    for (final (i, name) in ['a', 'b', 'c'].indexed) {
      File(small.output('one', name))
        ..writeAsStringSync('0123456789')
        ..setLastModifiedSync(DateTime.now().subtract(Duration(minutes: 10 - i)));
    }
    expect(await small.find('one', 'a'), isNotNull); // it plays, and nothing new comes
    expect(files(), ['a.mkv', 'b.mkv', 'c.mkv']);
    expect(await small.find('one', 'd'), isNull);
    expect(files(), ['b.mkv', 'c.mkv']);
  });
}
