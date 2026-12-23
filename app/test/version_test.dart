import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the panel has the version of the program', () {
    Iterable<String> found(String file, String pattern) =>
        RegExp(pattern, multiLine: true).allMatches(File(file).readAsStringSync()).map((match) => match[1]!);
    expect(
      found('pubspec.yaml', r'^version: ([\d.]+)').single,
      found('../include/rife.h', r'^#define RIFE_VERSION_[A-Z]+ (\d+)$').join('.'),
    );
  });
}
