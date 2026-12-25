import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ui/about.dart';

void main() {
  test('the panel says the version of its package', () {
    final package = RegExp(
      r'^version: ([\d.]+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    expect(version, package);
  });
}
