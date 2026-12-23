import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ui/player/about.dart';

void main() {
  test('the panel has the version of the program', () {
    final panel = RegExp(
      r'^version: ([\d.]+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    final program = RegExp(
      r'^#define RIFE_VERSION_[A-Z]+ (\d+)$',
      multiLine: true,
    ).allMatches(File('../include/rife.h').readAsStringSync()).map((m) => m[1]).join('.');
    expect(panel, program);
    expect(version, program);
  });
}
