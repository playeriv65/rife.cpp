import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../model/cleaner.dart';
import '../model/mpv_line.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../ports/log_store.dart';
import 'playback.dart';

/// What happened, a line each: program, engine, player and tools, without names of files or people ([Cleaner]). It stays on this computer until
/// somebody sends a report.
class Log {
  static const _started = 'started', _shown = 'shown', _hidden = 'hidden', _ended = 'ended';

  /// So many lines in a minute; what goes on for longer says nothing new and would push out how it began.
  static const _most = 120;

  final LogStore _store;
  final cleaner = Cleaner();

  final DateTime Function() _clock;

  /// Whether the program did not come to its end when it ran last.
  final bool crashed;

  /// [endsHidden]: whether the system may end the program while nobody sees it, as phones and browsers do.
  Log(LogStore store, {bool endsHidden = false, DateTime Function() clock = DateTime.now})
    : this._(store, clock, !store.shared && _broken(store.read(), endsHidden));
  Log._(this._store, this._clock, this.crashed);

  static bool _broken(String text, bool endsHidden) {
    final last = RegExp('^\\S+ \\S+ kit: ($_started|$_shown|$_hidden|$_ended)\\b', multiLine: true).allMatches(text);
    return switch (last.lastOrNull?[1]) {
      null || _ended => false,
      _hidden => !endsHidden,
      _ => true,
    };
  }

  /// Everything that is kept, the oldest first.
  String get text => _store.read();

  DateTime get now => _clock();

  void start(String facts) => _write('kit', '$_started, $facts');
  void hidden() => _write('kit', _hidden);
  void show() => _write('kit', _shown);
  void end() => _write('kit', _ended);

  /// Errors of this program itself, which nobody expected.
  void catchErrors() {
    final show = FlutterError.onError;
    FlutterError.onError = (details) {
      add('kit', '${details.exceptionAsString()}\n${details.stack}');
      show?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      add('kit', '$error\n$stack');
      return false; // printed as always
    };
  }

  (String, String)? _last;
  int _again = 0;
  DateTime? _minute;
  int _lines = 0;

  /// [part]: who says it.
  void add(String part, String text) {
    text = cleaner(text.trimRight()).replaceAll('\n', '\n  ');
    if (_last == (part, text)) {
      _again++;
      return;
    }
    if (_minute == null || _clock().difference(_minute!) >= const Duration(minutes: 1)) {
      _minute = _clock();
      _lines = 0;
    }
    if (_lines++ < _most) {
      _write(part, text);
      _last = (part, text);
    } else if (_lines == _most + 1) {
      _write(part, '(more than $_most lines in a minute, the rest is left out)');
    }
  }

  void _write(String part, String text) {
    if (_last?.$1 case final before? when _again > 0) {
      _store.add('$_time $before: (the same $_again times more)\n');
    }
    _last = null;
    _again = 0;
    _store.add('$_time $part: $text\n');
  }

  /// UTC, which does not say where somebody lives.
  String get _time =>
      _clock().toUtc().toIso8601String().replaceFirst('T', ' ').replaceFirst(RegExp(r'(?<=\.\d{3})\d*Z$'), 'Z');
}

/// Writes what [Playback] shows: a line for everything new about a film, after that at most every ten seconds, and one a minute.
class PlaybackLog {
  static const _pause = Duration(seconds: 10), _long = Duration(minutes: 1);
  final Playback _playback;
  final Log _log;
  PlaybackLog(this._playback, this._log);

  String? _address, _film;
  Object? _error, _state;
  final _seen = <Object>{};
  Duration? _at;
  final _time = Stopwatch()..start();

  void look() {
    final Playback(:status, :motion, :error, :notSmooth) = _playback;
    if (status.address != _address) {
      _address = status.address;
      _film = _state = null;
      _seen.clear();
      if (_address case final address?) _log.cleaner.hide(address);
    }
    if (status.title.isNotEmpty) _log.cleaner.hide(status.title);
    if ((error ?? notSmooth) case final why when why != _error) {
      _error = why;
      if (why != null) _log.add('player', 'error ${why.code}: ${mpvOutput(why.message)}');
    }
    // Known one after the other
    if (status.width == 0 || status.height == 0 || status.sourceFps == 0 && status.position == Duration.zero) return;
    if (_filmOf(status) case final film when film != _film) _log.add('player', _film = film);
    final state = (motion, status.smoothing?.quality, _playback.fps);
    final since = _at == null ? _long : _time.elapsed - _at!;
    if (state == _state ? since < _long || !status.playing : !_seen.add(state) && since < _pause) return;
    _state = state;
    _at = _time.elapsed;
    _log.add('player', _stateOf(motion, status));
  }

  static String _filmOf(PlayerStatus status) => [
    '${status.width}x${status.height}',
    '${status.sourceFps.toStringAsFixed(3)} fps',
    ?status.media.codec,
    'decoder ${status.media.decoder ?? 'processor'}',
    'screen ${status.screen.width}x${status.screen.height} ${status.screen.rate.round()} Hz',
  ].join(', ');

  static String _stateOf(Motion motion, PlayerStatus status) => [
    motion.name,
    if (status.smoothing case Smoothing(:final quality, :final meanMs, :final p95Ms)) ...[
      quality.name,
      'mean ${meanMs.toStringAsFixed(1)} ms',
      'P95 ${p95Ms.toStringAsFixed(1)} ms',
      'shown ${math.max(0, status.seen).round()} of ${status.fps.round()} fps',
    ],
    if (status.media.dropped > 0) '${status.media.dropped} dropped',
  ].join(', ');
}
