import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ui/labels.dart';

void main() {
  for (final (value, digits, text) in [
    (60, 0, '60'),
    (60, 2, '60'),
    (23.976, 2, '23.98'),
    (1.5, 2, '1.5'),
    (100, 1, '100'),
  ]) {
    test('$value with $digits digits is $text', () => expect(shortNumber(value, digits: digits), text));
  }

  test('an hour has its own place', () {
    expect(timeText(const Duration(seconds: 65)), '1:05');
    expect(timeText(const Duration(hours: 1, minutes: 2, seconds: 5)), '1:02:05');
  });
}
