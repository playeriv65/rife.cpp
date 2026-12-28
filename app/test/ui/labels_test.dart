import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/model/shortfall.dart';
import 'package:rife_panel/src/ports/rife.dart';
import 'package:rife_panel/src/ui/device_texts.dart';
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

  test('what is lost of a film, and why one is not converted', () {
    for (final (locale, lost, only) in [
      ('en', 'Not kept: HDR10+, Dolby Vision', 'Dolby Vision'),
      ('zh', '不保留：HDR10+、杜比视界', '杜比视界'),
    ]) {
      final l10n = lookupL10n(Locale(locale));
      expect(notKeptText(l10n, ['HDR10+', 'Dolby Vision']), lost);
      expect(errorText(l10n, const RifeException('dolby_vision_only', 'message')), contains(only));
    }
  });

  test('where the processor computes no text speaks of a slow GPU', () {
    for (final (locale, gpu) in [('en', 'GPU'), ('zh', '显卡')]) {
      final l10n = lookupL10n(Locale(locale));
      List<String> all({required bool processor}) {
        final texts = DeviceTexts(l10n, processor: processor);
        return [
          texts.label,
          texts.heavy(70),
          texts.handTooSlow,
          texts.allTooSlow,
          texts.shortfall(Shortfall.videos),
          texts.shortfall(Shortfall.level),
          texts.slower(20),
          texts.faster(20),
          texts.slowerReasons,
          texts.failed,
        ];
      }

      expect(all(processor: true).toSet().intersection(all(processor: false).toSet()), isEmpty);
      expect(all(processor: true), everyElement(isNot(contains(gpu))));
    }
  });
}
