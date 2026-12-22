import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the panel has the version of the program', () {
    String version(String file, String pattern) =>
        RegExp(pattern, multiLine: true).firstMatch(File(file).readAsStringSync())![1]!;
    expect(
      version('pubspec.yaml', r'^version: ([\d.]+)'),
      version('../CMakeLists.txt', r'^project\(rife VERSION ([\d.]+)'),
    );
  });
}
