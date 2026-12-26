import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/shortfall.dart';

void main() {
  final cases = (jsonDecode(File('test/data/shortfall.json').readAsStringSync()) as List).cast<Map<String, Object?>>();
  for (final one in cases) {
    test('${one['name']}', () {
      double number(String name) => (one[name]! as num).toDouble();
      final why = Shortfall.of(
        missed: number('missed'),
        busy: number('busy'),
        others: number('others'),
        compares: one['compares']! as bool,
        tooSlow: one['tooSlow']! as bool,
      );
      expect(why?.name, one['says']);
    });
  }

  test('three bad seconds in a row, not right after a change, and every reason once', () {
    final watch = ShortfallWatch();
    List<bool> play(List<double> missed) => [for (final share in missed) watch.second(share)];
    expect(play([1, 1, 1, 0.2, 0.2, 0, 0.2, 0.2, 0.2]), [...List.filled(8, false), true]);
    expect([watch.says(Shortfall.late), watch.says(Shortfall.late), watch.says(Shortfall.level)], [true, false, true]);
    watch.disturbed();
    expect(play([1, 1, 1, 1, 1]), everyElement(isFalse));
    watch.begin();
    expect(watch.says(Shortfall.late), isTrue);
  });
}
