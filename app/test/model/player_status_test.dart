import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';

void main() {
  // The same cases as those of web/src/figures.ts
  for (final one
      in (jsonDecode(File('test/data/figures.json').readAsStringSync()) as List).cast<Map<String, Object?>>()) {
    double number(String name) => (one[name]! as num).toDouble();
    test('figures: ${one['name']}', () {
      final fps = number('rate').roundToDouble();
      final status = PlayerStatus(
        sourceFps: number('source'),
        fps: fps,
        shown: fps * (1 - number('late')),
        smoothing: const Smoothing(level: '360/3', meanMs: 1, p95Ms: 1),
      );
      expect((status.fps, status.seen), (number('fps'), number('seen')));
      expect(status.newFps, closeTo(number('new_fps'), 1e-3));
      expect(status.allowedMs, closeTo(number('allowed_ms'), 1e-3));
      expect((status.fps - status.seen).round(), number('lost'));
    });
  }
}
