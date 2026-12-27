import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/comparison.dart';
import '../model/network.dart';
import '../model/smoothing.dart';
import '../ports/comparison_store.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'playback.dart';

/// What the two halves of a comparison have.
typedef Halves = ({RightHalf right, String level});

/// The demo in two halves: new frames on the left, the film or another method on the right. It is computed once and stays on this computer.
/// Where the computer is fast enough it plays while it is computed.
class DemoComparison extends ChangeNotifier {
  final Rife _rife;
  final Playback _playback;
  final Models _models;
  final ComparisonStore _store;
  final Demo demo;

  /// Of the program: another one may compute something else.
  final String _version;
  DemoComparison(this._rife, this._playback, this._models, this._store, this.demo, this._version) {
    _playback.addListener(_look);
    _playback.player.position.addListener(_keepAhead);
  }

  /// What plays; null: no comparison does.
  Halves? get shown => _playback.compares ? _shown : null;
  Halves? _shown;

  /// What is computed, or could not be.
  Halves? get wanted => _wanted ?? (_opening ? _shown : null);
  Halves? _wanted;
  RunProgress? get progress => _progress;
  RunProgress? _progress;
  RifeException? get error => _error;
  RifeException? _error;

  /// Whether something is said about the next one, in place of the film.
  bool get waits => (_abort != null && _way != _Way.plays) || _error != null || _opening;

  /// Whether the player does not have it yet after it was computed.
  bool _opening = false;
  Completer<void>? _abort;
  _Way _way = _Way.open;

  /// Whether this computer is too slow to play the next one while it is computed.
  bool get tooSlow => _tooSlow;
  bool _tooSlow = false;

  /// The whole file of the one that began to play before it was whole. The player goes over to it at the end.
  String? _whole;

  /// Whether the film that waits played.
  bool _plays = false;

  /// Whether the film that waits is a file that is gone, or not whole.
  bool _cut = false;

  /// Of the demo.
  int _lines = 0;
  Duration _length = Duration.zero;

  /// What the player was asked for when this began, and what it was asked for from here since then.
  String? _asked, _next;
  bool get _same => _playback.asked == _asked || _playback.asked == _next;

  /// Whether the player says something about the one that plays while it is computed, and not about the film before.
  bool get _follows => _way == _Way.plays && _playback.status.address == _next;

  /// That of a preset, as in the player; null before the network is known.
  String? _levelOf(Preset preset) =>
      _playback.speedTest.speedsFor(_lines)?.of(preset) ?? _models.current?.levelsFor(_lines)?.presets[preset];

  /// The levels that can be chosen, the fastest first, with the best preset that has them; null: the one that the user chose by hand.
  Map<String, Preset?> get levels => {for (final preset in Preset.values) ?_levelOf(preset): preset, ?_byHand: null};
  String? get _byHand {
    final level = _playback.byHand;
    return _models.current?.levelsFor(_lines)?.all.contains(level) == true ? level : null;
  }

  /// The level of the player, for the first comparison.
  String get _usual => _byHand ?? _levelOf(_playback.preset ?? Preset.quality)!;

  /// Whether the demo plays, as it is or in halves.
  bool get offered => _playback.compares || _playback.status.address == demo.address;

  /// Plays the demo, against the film at first.
  Future<void> open() {
    _shown = null;
    return show();
  }

  /// The demo as a film like others, on from the same moment.
  Future<void> off() => _playback.open(demo.address, start: _playback.player.position.value);

  /// Shows the comparison: at once if it is there, else while it is computed if this computer is fast enough for that, else afterwards.
  /// What is not said stays as it is. Again after an error.
  Future<void> show({RightHalf? right, String? level}) async {
    final before = _wanted ?? _shown;
    _cut = _cut || (_abort != null && _way == _Way.plays);
    _abort?.complete();
    final abort = _abort = Completer(), from = offered ? _playback.player.position.value : Duration.zero;
    _way = _Way.open;
    _error = _progress = _whole = null;
    _tooSlow = _opening = false;
    _asked = _next = _playback.asked;
    _plays = _plays || _playback.status.playing;
    _playback.makeRoom();
    notifyListeners();
    try {
      if (_lines == 0) {
        final film = await _rife.probe(demo.address);
        _lines = film.height;
        _length = film.duration;
      }
      final model = await _network(abort.future);
      final wanted = _wanted = (
        right: right ?? before?.right ?? RightHalf.film,
        level: level ?? before?.level ?? _usual,
      );
      notifyListeners();
      final set = [demo.version, model.id, model.date, _version].join(' ').replaceAll(RegExp(r'[^\w. -]'), '_');
      final file = 'Tears of Steel, ${wanted.right.name}, ${wanted.level.replaceAll('/', '-')}';
      final there = await _store.find(set, file);
      final address = there ?? await _compute(wanted, model, set, file, abort);
      if (_abort != abort) return;
      _abort = null;
      if (_way == _Way.plays) {
        _whole = address;
        _look();
      } else {
        _opening = there == null;
        await _open(address, wanted, start: there == null ? Duration.zero : from);
      }
    } on RifeException catch (error) {
      if (_abort != abort) return;
      if (_way == _Way.plays) _stop();
      _abort = null;
      _error = error;
    }
    notifyListeners();
  }

  Future<void> _open(String address, Halves halves, {Duration start = Duration.zero, Duration? grows}) async {
    _shown = halves;
    _wanted = _whole = null;
    _plays = _cut = false;
    _next = address;
    await _playback.open(address, start: start, compares: true, grows: grows);
    if (_next == address) _asked = address; // what was there before is over
  }

  /// A browser reads the network only now, and with it the levels that it has.
  Future<Network> _network(Future<void> abort) async {
    await _models.ready;
    if (_models.current?.levels.isEmpty ?? false) {
      await _rife.run('model.download', {'model': _models.current!.id}, abort: abort);
      await _models.again();
    }
    return _models.current ?? (throw const RifeException('model_missing', ''));
  }

  Future<String> _compute(Halves halves, Network model, String set, String file, Completer<void> abort) async {
    final made = await _rife.run(
      'video.compare',
      {
        'input': demo.address,
        'output': _store.output(set, file),
        'right': halves.right.name,
        'level': halves.level,
        'model': model.id,
      },
      replace: true,
      abort: abort.future,
      onProgress: (progress) async {
        if (_abort != abort) return;
        _progress = progress;
        if (_way == _Way.open) _decide(() => _store.growing(set, file), halves, abort);
        _keepAhead();
        notifyListeners();
      },
    );
    return made['output']! as String;
  }

  // Playing while it is computed

  /// How long the speed is measured, and how much film has to be there when it begins to play.
  static const _measured = Duration(seconds: 1), _first = Duration(milliseconds: 1500);

  /// After this it is too slow: what comes first takes longer.
  static const _patience = Duration(seconds: 2);

  /// What may still be on its way through the encoder.
  static const _late = Duration(seconds: 1);

  /// The film takes something of the computer too, and no speed is always the same.
  static const _spare = 1.25;

  Duration get _made => _length * (_progress?.fraction ?? 0);

  /// Whether the rest is computed before [left] of the film has played.
  bool _keepsUp(Duration remaining, Duration left) => remaining * _spare <= left * (1 / _playback.status.media.speed);

  /// Once for every computing: a film that begins and stops again and again is worse than one that waits.
  Future<void> _decide(Future<String?> Function() growing, Halves halves, Completer<void> abort) async {
    final RunProgress(:fraction, :remaining) = _progress!;
    if (remaining == null || fraction >= 1) return;
    final since = remaining * (fraction / (1 - fraction));
    if (since < _measured) return;
    if (!_keepsUp(remaining, _length)) {
      if (since < _patience) return;
      _way = _Way.waits;
      _tooSlow = true;
      return;
    }
    if (_made < _first) return;
    _way = _Way.waits; // where it cannot be played yet
    final address = await growing();
    if (address == null || _abort != abort) return;
    _way = _Way.plays;
    _opening = true;
    await _open(address, halves, grows: _length);
  }

  Duration _at = Duration.zero;

  /// The film must not get to where nothing is yet.
  void _keepAhead() {
    final at = _playback.player.position.value, went = at - _at > const Duration(seconds: 1);
    _at = at;
    if (_abort == null || !_follows || _progress!.fraction >= 1 || at + _late <= _made) return;
    _stop();
    _tooSlow = !went; // forward in the film, by hand
    notifyListeners();
  }

  void _stop() {
    _way = _Way.waits;
    _wanted = _shown;
    _cut = true;
    _playback.pause();
  }

  /// Ends the computing, or takes the message away: what was there before is there again, or the demo without halves.
  void cancel() {
    final whole = offered && !_cut && !_opening, plays = _plays;
    if (!end()) return;
    if (!whole) {
      _playback.openDemo();
    } else if (plays) {
      _playback.player.command(['set_property', 'pause', false]);
    }
  }

  /// Ends the computing. Whether the same film is there as when it began.
  bool end() {
    final same = _same;
    _abort?.complete();
    _abort = _progress = _wanted = _error = _whole = null;
    _plays = _cut = _opening = false;
    notifyListeners();
    return same;
  }

  /// Another film was opened or this one closed, or it is at its end or cannot be played before it is whole.
  void _look() {
    if (_opening && (_playback.error != null || _playback.status.address == _next)) {
      _opening = false;
      notifyListeners();
    }
    if (_abort == null && _error == null && _whole == null && !_opening) return;
    if (!_same) {
      end();
      return;
    }
    if (_way != _Way.plays || !(_playback.error != null || (_follows && _playback.status.ended))) return;
    if (_whole case final whole?) {
      _open(whole, _shown!);
    } else if (_abort != null) {
      _stop();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _abort?.complete();
    _abort = null;
    _playback.removeListener(_look);
    _playback.player.position.removeListener(_keepAhead);
    super.dispose();
  }
}

/// How a comparison that is computed is shown.
enum _Way {
  /// Not known yet.
  open,

  /// While it is computed.
  plays,

  /// When it is whole.
  waits,
}
