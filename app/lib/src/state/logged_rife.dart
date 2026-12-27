import 'dart:convert';
import 'dart:typed_data';

import '../model/action.dart';
import '../model/video_info.dart';
import '../ports/rife.dart';
import 'log.dart';

/// [Rife] that writes into the log what was asked, what came of it and how long it took. The engine behind it says there why something failed.
class LoggedRife implements Rife {
  final Rife _rife;
  final Log _log;
  LoggedRife(this._rife, this._log);

  /// What of a result is not kept: files, and what a report has already.
  static const _known = {..._files, 'ok', 'uuid', 'features'};

  /// Parameters and results that name files.
  static const _files = {'input', 'output', 'first', 'second', 'names', 'player', 'folder'};

  /// Lists are asked for again and again; only their failures count.
  static bool _isWork(String action) =>
      action.startsWith('video.') ||
      action.startsWith('images.') ||
      action.startsWith('model.') && action != 'model.list' ||
      const {'device.benchmark', 'device.describe', 'device.presets', 'device.try', 'device.tune'}.contains(action);

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  }) async {
    for (final name in _files) {
      if (arguments[name] case final String file) _log.cleaner.hide(file);
    }
    if (_isWork(action)) {
      _log.add(
        'rife',
        [
          action,
          for (final MapEntry(:key, :value) in arguments.entries)
            if (!_files.contains(key)) '$key=$value',
        ].join(' '),
      );
    }
    final begin = _log.now;
    String after() => 'after ${(_log.now.difference(begin).inMilliseconds / 1000).toStringAsFixed(1)} s';
    try {
      final result = await _rife.run(
        action,
        arguments,
        replace: replace,
        dryRun: dryRun,
        onProgress: onProgress,
        onNotKept: onNotKept,
        onFields: onFields,
        abort: abort,
      );
      if (_isWork(action)) {
        final told = {
          for (final MapEntry(:key, :value) in result.entries)
            if (!_known.contains(key)) key: value,
        };
        _log.add('rife', '$action done ${after()}: ${jsonEncode(_log.cleaner.all(told))}');
      }
      return result;
    } on RifeException catch (e) {
      _log.add('rife', '$action failed ${after()}: ${_why(e)}');
      rethrow;
    }
  }

  /// What went wrong with a file is said by the code; the message names the file.
  static String _why(RifeException e) => e.code.startsWith(RegExp('input_|output_')) ? e.code : '$e';

  @override
  Stream<Uint8List> frames(
    String input, {
    required Duration start,
    required double fps,
    required int width,
    required int height,
  }) {
    _log.cleaner.hide(input);
    return _rife.frames(input, start: start, fps: fps, width: width, height: height).handleError((Object e) {
      _log.add('rife', 'video.frames failed at ${start.asSeconds} s: ${_why(e as RifeException)}');
      throw e;
    }, test: (e) => e is RifeException);
  }
}
