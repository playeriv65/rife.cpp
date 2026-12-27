import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../ports/reports.dart';
import 'devices.dart';
import 'preferences.dart';
import 'speed_test.dart';

/// Sends what a speed test found, when a person has said yes to that, and never before.
class SpeedReports {
  final Reports _reports;
  final Preferences _preferences;
  final Devices _devices;

  /// See the reports of `Reporter`.
  final String _program, _platform, _system;
  SpeedReports(
    this._reports,
    this._preferences,
    this._devices, {
    required this._program,
    required this._platform,
    required this._system,
  });

  /// true: each whole test is sent when it ends. false: never, and nobody asks. null: not answered yet.
  static const _automatic = 'sendSpeeds';

  /// When the test ran that was answered for alone.
  static const _answered = 'speedAnswered';

  /// That of the first GPU, as an example of what is sent.
  SpeedTest get test => _devices.speedTest;

  Listenable get changes => _preferences;
  bool get automatic => _preferences[_automatic] == true;
  set automatic(bool on) => _preferences[_automatic] = on;

  /// Whether to ask below the results of this [test].
  bool asks(SpeedTest test) =>
      _preferences[_automatic] == null &&
      test.progress == null &&
      test.testedAt != null &&
      test.testedAt != _preferences[_answered];

  void refuse() => automatic = false;

  /// [always]: and each later one by itself.
  Future<void> send(SpeedTest test, {required bool always}) {
    if (always) automatic = true;
    _preferences[_answered] = test.testedAt;
    return _send(test);
  }

  void tested(SpeedTest test) {
    if (automatic) unawaited(_send(test));
  }

  /// All that goes along; null before a test. Named one by one, so that nothing else can slip in.
  Json? contentOf(SpeedTest test) {
    final report = test.report;
    if (report == null || test.testedAt == null) return null;
    final device = _devices.deviceOf(test);
    return {
      'format': 1,
      'kind': 'speed',
      'platform': _platform,
      'system': _system,
      'program': _program,
      'engine': ?test.version,
      'model': ?test.model,
      'device': ?test.gpu,
      'driver': ?device?.driver,
      'features': [
        for (final feature in device?.features ?? const [])
          {'id': feature.id, 'present': feature.present, 'use': feature.use.code, 'value': feature.value},
      ],
      'sizes': [
        for (final size in (report['sizes']! as List).cast<Json>())
          {
            'lines': size['lines'],
            'items': [
              for (final item in (size['items']! as List).cast<Json>())
                {
                  for (final name in const ['level', 'gpu_mean_ms', 'gpu_p99_ms']) name: item[name],
                },
            ],
          },
      ],
      'rates': ?(test.rates ?? test.now)?.json,
      'settled': report['settled'] != false,
      'busy': test.busy,
    };
  }

  Future<void> _send(SpeedTest test) async {
    try {
      await _devices.loading;
      if (contentOf(test) case final content?) await _reports.send(jsonEncode(content), speed: true);
    } on ReportException {
      // The next test sends again; nobody waits for this
    }
  }
}
