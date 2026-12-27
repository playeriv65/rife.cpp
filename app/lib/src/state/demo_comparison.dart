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

/// The demo in two halves: new frames on the left, the film or another method on the right. It is computed before it plays, once, and stays on this computer.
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
  }

  /// What plays; null: no comparison does.
  Halves? get shown => _playback.compares ? _shown : null;
  Halves? _shown;

  /// What is computed, or could not be.
  Halves? get wanted => _wanted;
  Halves? _wanted;
  RunProgress? get progress => _progress;
  RunProgress? _progress;
  RifeException? get error => _error;
  RifeException? _error;

  /// Whether something is said about the next one, in place of the film.
  bool get waits => _abort != null || _error != null;
  Completer<void>? _abort;

  /// Whether the film that waits played.
  bool _plays = false;

  /// Of the demo.
  int _lines = 0;
  String? _asked;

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

  /// Shows the comparison, computed if it has to be; what is not said stays as it is. Again after an error.
  Future<void> show({RightHalf? right, String? level}) async {
    final before = _wanted ?? shown;
    _abort?.complete();
    final abort = _abort = Completer(), from = _playback.compares ? _playback.player.position.value : Duration.zero;
    _error = _progress = null;
    _asked = _playback.asked;
    _plays = _plays || _playback.status.playing;
    _playback.makeRoom();
    notifyListeners();
    try {
      if (_lines == 0) _lines = (await _rife.probe(demo.address)).height;
      final model = await _network(abort.future);
      final wanted = _wanted = (
        right: right ?? before?.right ?? RightHalf.film,
        level: level ?? before?.level ?? _usual,
      );
      notifyListeners();
      final set = [demo.version, model.id, model.date, _version].join(' ').replaceAll(RegExp(r'[^\w. -]'), '_');
      final file = 'Tears of Steel, ${wanted.right.name}, ${wanted.level.replaceAll('/', '-')}.mp4';
      final address =
          await _store.find(set, file) ?? await _compute(wanted, model, _store.output(set, file), abort.future);
      if (_abort != abort) return;
      _abort = _wanted = null;
      _shown = wanted;
      _plays = false;
      await _playback.open(address, start: from, compares: true);
    } on RifeException catch (error) {
      if (_abort != abort) return;
      _abort = null;
      _error = error;
    }
    _progress = null;
    notifyListeners();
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

  Future<String> _compute(Halves halves, Network model, String output, Future<void> abort) async {
    final made = await _rife.run(
      'video.compare',
      {'input': demo.address, 'output': output, 'right': halves.right.name, 'level': halves.level, 'model': model.id},
      replace: true,
      abort: abort,
      onProgress: (progress) {
        _progress = progress;
        notifyListeners();
      },
    );
    return made['output']! as String;
  }

  /// Ends the computing, or takes the message away: what was there before is there again.
  void cancel() {
    _abort?.complete();
    _abort = _progress = _wanted = _error = null;
    if (_plays && _playback.asked == _asked) _playback.player.command(['set_property', 'pause', false]);
    _plays = false;
    notifyListeners();
  }

  /// Another film was opened.
  void _look() {
    if (waits && _playback.asked != _asked) cancel();
  }

  @override
  void dispose() {
    _abort?.complete();
    _abort = null;
    _playback.removeListener(_look);
    super.dispose();
  }
}
