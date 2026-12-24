@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/web/web_rife.dart';

import '../support/contract.dart' as contract;

void main() {
  test('the options of a page are options of the program, with the same values', () {
    final all = {for (final action in contract.actions) action['id']: action['parameters']! as Json};
    for (final action in WebRife.actions('4.25.lite-exits')) {
      final program = all[action['id']]!['properties']! as Json;
      final page = (action['parameters']! as Json)['properties']! as Json;
      for (final MapEntry(:key, :value) in page.entries) {
        final own = {...program[key]! as Json}
          ..removeWhere((name, _) => const {'description', 'minimum'}.contains(name));
        if (key == 'device') own.remove('values_from'); // one GPU is all that a browser shows
        expect(value, own, reason: '${action['id']} $key');
      }
      // What it lacks: the name of the file, and ProRes
      expect(
        program.keys.toSet().difference(page.keys.toSet()).difference({
          'output',
          'format',
          'device',
          'width',
          'height',
          'seconds',
        }),
        isEmpty,
      );
    }
  });

  test('options that are not said are the default ones', () {
    expect(WebRife.withDefaults('video.interpolate', {'input': 'a'}, 'm'), {
      'input': 'a',
      'fps': '60',
      'model': 'm',
      'quality': 'best',
    });
    final slow = WebRife.withDefaults('video.slow_motion', {'input': 'a', 'slowdown': 4}, 'm');
    expect(slow, {'input': 'a', 'slowdown': 4, 'sound': 'slow', 'model': 'm', 'quality': 'best'});
  });
}
