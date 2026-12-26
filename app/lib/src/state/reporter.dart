import 'dart:convert';

import '../model/action.dart';
import '../ports/reports.dart';
import 'devices.dart';
import 'log.dart';
import 'preferences.dart';

/// Puts a report together and sends it, when a person says so and never else.
class Reporter {
  final Reports _reports;
  final Log log;
  final Preferences _preferences;
  final Devices _devices;

  /// The version of this program, `web` or the kind of system, and the system with its version.
  final String _program, _platform, _system;

  /// What the extension of a browser has written down about the videos on other pages; null elsewhere.
  final Future<String> Function()? _videosOfPages;
  String _videos = '';
  Reporter(
    this._reports,
    this.log,
    this._preferences,
    this._devices, {
    required this._program,
    required this._platform,
    required this._system,
    this._videosOfPages,
  });

  /// Of the settings only these go along; the others are films that were played, or in the report already.
  static const _settings = ['language', 'smooth', 'level', 'fps', 'model', 'volume', 'boost'];

  /// Soon after the start the GPU and its times are not known yet. A GPU that never answers is a reason for a report, so this waits for a moment only.
  Future<void> ready() => [
    _devices.loading,
    _devices.speedTest.known,
    if (_videosOfPages case final videos?) videos().then((text) => _videos = text),
  ].wait.timeout(const Duration(seconds: 3), onTimeout: () => const []);

  /// What a report would have now. [about]: the code of the error that it was asked for at, or the page.
  Json collect(String about) {
    for (final film in _preferences['recent'] as List<Object?>? ?? const []) {
      if (film case {'address': final String address, 'title': final String title}) {
        log.cleaner
          ..hide(address)
          ..hide(title);
      }
    }
    final test = _devices.chosen == null ? _devices.speedTest : _devices.testOf(_devices.chosen!);
    final Json report = {
      'format': 1,
      'about': about,
      'program': _program,
      'engine': test.version,
      'platform': _platform,
      'system': _system,
      'texts': _preferences.language,
      'devices': [
        for (final device in _devices.all) {...device.json}..removeWhere((key, _) => key == 'uuid' || key == 'ok'),
      ],
      'videos': _videos.isEmpty ? null : _videos,
      'benchmark': test.report,
      'rates': test.rates?.json,
      'settings': {for (final name in _settings) name: ?_preferences[name]},
    }..removeWhere((_, value) => value == null);
    return {...log.cleaner.all(report)! as Json, 'log': log.cleaner.names(log.text)};
  }

  /// [said]: what the person wrote. Returns the number of the report.
  Future<String> send(Json report, String said) async {
    final number = await _reports.send(jsonEncode({...report, 'said': said.trim()}));
    log.add('kit', 'report $number was sent');
    return number;
  }

  /// The form for an issue with [number] and the GPU filled in.
  Uri issue(String number) => Uri.https('github.com', '/playeriv65/rife.cpp/issues/new', {
    'template': 'bug.yml',
    'report': number,
    'device': [
      if (_devices.all.firstOrNull case final device?) [device.name, ?device.driver].join(' '),
      _system,
    ].join(', '),
  });
}
