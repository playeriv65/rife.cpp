import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'preferences.dart';

/// The GPU, or the processor, has another speed than when it was last measured.
class SpeedChange {
  /// How many times as long it takes for a frame.
  final double slowdown;

  /// The presets that are another level now, by the lines of the picture and frames per second.
  final Map<(int lines, int fps, Preset), String> _levels;
  const SpeedChange(this.slowdown, this._levels);

  Map<Preset, String> at(int lines, int fps) => {
    for (final preset in Preset.values) preset: ?_levels[(lines, fps, preset)],
  };
}

/// Finds out once per computer and model how fast it makes new frames, and which levels of the network the presets are on it. The results count for one GPU with its
/// driver, one model and one version of the program; when any of them changes the test runs again. Computers lower their clock and people change settings, so
/// every later start takes a brief look: it renews the times of 1080p, and where the GPU has another speed now the whole test follows. It keeps the GPU busy, so it
/// never runs beside a video: what one interrupts waits for the next start of the program.
class SpeedTest extends ChangeNotifier {
  final Rife _rife;
  final Preferences _preferences;
  final Models _models;

  /// The GPU, by its number; null: what the program takes where none is chosen, for the tools and the player too.
  final String? _device;
  final DateTime Function() _clock;

  /// The whole test has ended with results.
  final void Function(SpeedTest test)? _onTested;
  SpeedTest(this._rife, this._preferences, this._models, {this._device, this._clock = DateTime.now, this._onTested}) {
    _known = _identify();
    _models.addListener(_modelChanged);
  }

  /// Done when it is clear which results are those of this computer.
  late final Future<void> _known;
  Future<void> get known => _known;

  /// The size of picture that [stateOf] is about, and a brief look.
  static const lines = 1080;

  /// Times of the same GPU in the same state differ by less than this share.
  static const _noise = 0.15;

  /// Longer than another level by this factor is no accident of the last digits.
  static const _clearly = 1.1;

  /// ms for a new frame of film: at 60 every second one of its 24 frames is shown and 48 are new, at 120 all are shown and 96 are new.
  static double msFor(int fps) => 1000 / (fps == 60 ? 48 : fps - 24);

  /// The GPU with its driver, and the version of the program.
  String? _computer, _version;
  String? _model;
  String? get _key => _computer == null || _model == null ? null : '$_computer $_model $_version';
  String? _gpu, _driver;

  /// The name of what was tested: the GPU, or the processor in its place.
  String? get gpu => _result?['device'] as String? ?? _gpu;

  /// Whether the processor computes: there is no GPU for it, or the test has found that it computes wrong pictures.
  bool get processor => _result?['processor'] as bool? ?? _id == Device.processorId;

  String? _id;

  /// The tested model with its date.
  String? get model => _model;

  /// The version of the program `rife`.
  String? get version => _version;
  Completer<void>? _abort;
  Future<void>? _running;
  double? _progress;

  /// 0 to 1 while the test runs.
  double? get progress => _progress;

  /// The results of a busy computer: forgotten with the program, and the test runs again at its next start.
  Json? _doubtful;

  /// Whether the computer had other work while it was tested. Where only the GPU had some the results are kept: nobody knows when it will have none.
  bool get busy => _doubtful != null || _result?['settled'] == false;

  /// `sizes`, `rates` and `at` of the whole test, and in `now` the same of the last brief look after it.
  Json? get _result => (_preferences['speed'] as Json?)?[_key] as Json? ?? _doubtful;
  Json? get _latest => _result?['now'] as Json? ?? _result;
  static List<Json> _sizesOf(Json? result) => (result?['sizes'] as List? ?? const []).cast<Json>();

  /// `sizes` of the whole test, for actions that ask for them.
  List<Json> get measured => _sizesOf(_result);

  /// For every size of picture, the smallest first; none before the test.
  List<SizeSpeeds> get sizes => _renewed(_sizesOf(_result?['now'] as Json?));

  /// Those of the whole test, with the times of [newer] sizes in place of theirs.
  List<SizeSpeeds> _renewed(List<Json> newer) => [
    for (final size in _sizesOf(_result))
      SizeSpeeds.fromJson({
        ...size,
        'items': [
          ...size['items']! as List,
          for (final one in newer)
            if (one['lines'] == size['lines']) ...one['items']! as List,
        ],
      }),
  ];

  /// What memory and arithmetic of the GPU reached when it was last looked at, and when that was.
  Rates? get now => switch (_latest?['rates']) {
    final Json rates => Rates.fromJson(rates),
    _ => null,
  };
  DateTime? get at => DateTime.tryParse('${_latest?['at']}');

  /// When it has changed the presets at this start.
  SpeedChange? get change => _change;
  SpeedChange? _change;

  /// What the test that runs has said so far (docs/cli.md): compiled and needed kernels of levels, the level that is being timed, and the sizes with what was found.
  Json? _kernels, _timing;

  /// null: no levels are being timed.
  List<Json>? _found;
  static SizeSpeeds? _of(int lines, List<Json> sizes) =>
      _at(lines, [for (final size in sizes) SizeSpeeds.fromJson(size)]);
  static SizeSpeeds? _at(int lines, List<SizeSpeeds> sizes) => sizes.where((size) => size.lines == lines).firstOrNull;

  /// When the whole test found what is known; null before it.
  String? get testedAt => _result?['at'] as String?;

  /// Whether the test is about all sizes, and not a brief look at [lines].
  bool _whole = false;

  /// Whether the kernels and times are those of this start.
  bool _looked = false;

  /// The levels that are timed, of all sizes, the fastest first; none before the network is on this computer.
  List<String> get levelNames => _models.current?.automaticNames ?? const [];

  /// The sizes that have them, by their lines.
  List<int> get levelSizes => [for (final size in _models.current?.levels ?? const <SizeLevels>[]) size.lines];

  /// The presets that are this [level] at [fps] frames per second. While the test runs those of the test before stay until there is a new one.
  List<Preset> presetsAt(int lines, String level, {required int fps}) {
    final known = _at(lines, sizes), now = _whole && _found != null ? _of(lines, _found!) : null;
    return [
      for (final preset in Preset.values)
        if ((now?.foundOf(preset, fps: fps) ?? known?.foundOf(preset, fps: fps)) == level) preset,
    ];
  }

  /// What all levels of a size have in common once each of them is done: whether they keep up; null where they differ, or it is not known of each.
  bool? agreedAt(int lines, int fps) {
    final states = [for (final level in levelNames) ?levelState(lines, level)];
    return switch ({for (final state in states) state.timing == Timing.done ? state.keepsUp[fps] : null}.toList()) {
      [final only] => only,
      _ => null,
    };
  }

  /// What is known of a [level] for pictures of so many [lines]; null: that size does not have it, or it is only taken when it is named, and never timed.
  LevelState? levelState(int lines, String level) {
    final order = _models.current?.levels.where((size) => size.lines == lines).firstOrNull?.automatic ?? const [];
    if (!order.contains(level)) return null;
    LevelState done(SizeSpeeds? size) => size == null
        ? const LevelState(Timing.none)
        : LevelState(
            Timing.done,
            speed: size.levels[level],
            keepsUp: {
              for (final fps in const [60, 120]) fps: _keepsUp(size, order, level, fps),
            },
          );

    final known = _at(lines, sizes), found = _found;
    if (found == null || !_whole && lines != SpeedTest.lines) return done(known);
    final now = _of(lines, found);
    if (now == null || !now.levels.containsKey(level) && !now.over) {
      final running = _timing?['lines'] == lines && _timing?['level'] == level;
      return LevelState(running ? Timing.running : Timing.waiting, speed: known?.levels[level]);
    }
    return done(_whole ? now : _at(lines, _renewed(found)));
  }

  /// A level that was not timed is faster than those after it in [order] and slower than those before it.
  static bool? _keepsUp(SizeSpeeds size, List<String> order, String level, int fps) {
    if (size.levels[level] case final speed?) return keepsUp(speed, fps: fps);
    bool some(Iterable<String> levels, {required bool keepUp}) => levels.any(
      (other) => switch (size.levels[other]) {
        final speed? => keepsUp(speed, fps: fps) == keepUp,
        null => false,
      },
    );
    final place = order.indexOf(level);
    if (some(order.skip(place + 1), keepUp: true)) return true;
    return some(order.take(place), keepUp: false) ? false : null;
  }

  PresetState stateOf(Preset preset, {int fps = 60}) {
    final here = _models.current?.levelsFor(lines);
    PresetState state(Readiness readiness, {SizeSpeeds? size, SizeSpeeds? newer, (int, int)? kernels}) {
      final level = size?.foundOf(preset, fps: fps) ?? here?.presets[preset];
      final speed = newer?.levels[level] ?? size?.levels[level];
      return PresetState(
        readiness,
        level: level,
        p99Ms: speed?.p99Ms,
        kernels: kernels,
        keepsUp: speed == null || keepsUp(speed, fps: fps),
      );
    }

    final known = speedsFor(lines);
    final sizes = _found;
    if (sizes == null) {
      return state(known != null && (_looked || _over) ? Readiness.ready : Readiness.waiting, size: known);
    }
    final found = _of(lines, sizes);
    if (found?.foundOf(preset, fps: fps) != null) {
      // A brief look keeps the presets, or the whole test follows
      return state(Readiness.ready, size: _whole ? found : known, newer: found);
    }
    final counts = _kernels?['test_picture'] ?? _kernels?[here?.presets[preset]];
    return switch (counts) {
      [final int done, final int needed] when done < needed => state(
        Readiness.compiling,
        size: known,
        kernels: (done, needed),
      ),
      null when _kernels == null => state(Readiness.waiting, size: known),
      [_, 0] => state(Readiness.waiting, size: known),
      // One after the other, the fastest first
      _ => state(
        Preset.values.take(preset.index).every((faster) => found?.foundOf(faster, fps: fps) != null)
            ? Readiness.measuring
            : Readiness.waiting,
        size: known,
      ),
    };
  }

  /// Those for pictures of so many [lines].
  SizeSpeeds? speedsFor(int lines) => forLines(sizes, lines, (size) => size.lines);

  /// Says that the GPU with its present driver computes wrong pictures.
  RifeException? get wrong => _wrong;
  RifeException? _wrong;

  /// Why else the last test found nothing.
  RifeException? get failure => _failure;
  RifeException? _failure;

  /// What is known, as the program said it, for a report; null before the test.
  Json? get report => _result == null && (_wrong ?? _failure) == null
      ? null
      : {
          'device': ?gpu,
          'driver': ?_driver,
          'model': ?_model,
          'busy': busy,
          'error': ?(_wrong ?? _failure)?.toString(),
          ...?_result,
        };

  /// Whether there is no network to test.
  bool get noModel => _computer != null && _asked && _model == null;
  bool _asked = false;

  bool _disposed = false;

  /// Nothing more is tested before the next start of the program: a video or the user ended it.
  bool _over = false;

  /// The model has been tested since the start of the program, with results or without.
  bool _tried = false;

  /// What the GPU reaches in small kernels, whatever the model; null before the test.
  Rates? get rates => _allRates == null ? null : Rates.fromJson({..._allRates!, ...?now?.json});
  Json? get _allRates => processor ? null : (_preferences['rates'] as Json?)?['$_computer $_version'] as Json?;

  /// Whether the GPU has the time for new frames of a level.
  static bool keepsUp(Speed speed, {int fps = 60}) => speed.p99Ms <= msFor(fps);

  /// Tests the presets once more, and with [rates] everything. What is known stays until there is something new.
  Future<void> again({bool rates = true}) {
    _over = false;
    return run(again: true, rates: rates);
  }

  /// Finds out what the presets are, or looks whether that still holds: a few seconds of work, once per start. With [rates] also what [rates] says.
  Future<void> run({bool again = false, bool rates = false}) async {
    _asksRates |= rates;
    await _known;
    while (_running != null) {
      await _running; // that of the model before, which ends, or one that somebody else asked for
    }
    try {
      await (_running = _run(again, rates));
    } finally {
      _running = null;
    }
  }

  /// Whether a level took clearly longer than a better one in the whole test: something disturbed it. A test that was made for this reason is believed.
  bool get _isDoubtful =>
      _result?['repeated'] != true &&
      _sizesOf(_result).map(SizeSpeeds.fromJson).any((size) {
        final order = _models.current?.levelsFor(size.lines)?.automatic ?? const <String>[];
        final times = [for (final level in order) ?size.levels[level]?.p99Ms];
        return times.indexed.any((one) => times.skip(one.$1 + 1).any((better) => one.$2 > _clearly * better));
      });

  Future<void> _run(bool again, bool withRates) async {
    final model = _models.current;
    if (_over || _rests || _key == null || model == null) return;
    final doubted = !_tried && _isDoubtful;
    final presets = again || doubted || !_tried && _result == null, look = !presets && !_looked && _result != null;
    final small = withRates && (again || _allRates == null);
    if (!presets && !look && !small) return;
    final abort = _abort = Completer();
    _show(0);
    final share = small ? 0.6 : 1.0; // of the whole time
    final before = testedAt;
    if (presets) {
      _change = null;
      await _findPresets(model.id, abort, share, repeated: doubted);
    }
    if (look && await _hasChanged(model.id, abort, share)) await _adapt(model.id, abort, share);
    _found = null;
    if (small && !processor && !abort.isCompleted) {
      notifyListeners();
      await _measureRates(abort.future);
    }
    _abort = null;
    _show(null);
    if (testedAt != null && testedAt != before) _onTested?.call(this);
  }

  Future<Json?> _ask(String model, Completer<void> abort, double share, {bool briefly = false}) async {
    _kernels = _timing = _wrong = _failure = null;
    _found = const [];
    _whole = !briefly;
    var reads = false;
    try {
      final result = await _rife.run(
        'device.presets',
        {'model': model, 'device': ?_device, if (briefly) 'extent': 'brief'},
        onProgress: (progress) => _show(share * progress.fraction),
        onFields: (fields) {
          _kernels = fields['kernels'] as Json?;
          _timing = fields['timing'] as Json?;
          _found = (fields['sizes'] as List? ?? const []).cast<Json>();
          if (!reads && _models.current?.levels.isEmpty == true) {
            reads = true;
            _models.again(); // a browser has read the network now
          }
          notifyListeners();
        },
        abort: abort.future,
      );
      if (abort.isCompleted) return null; // the results may be those of another model
      _looked = true;
      return {
        'sizes': result['sizes'],
        'device': ?result['device'],
        'processor': ?result['processor'],
        'rates': ?result['rates'],
        'at': _clock().toIso8601String(),
        'cpu': ?result['cpu_mean_ms'],
        if (result['settled'] == false) 'settled': false,
      };
    } on RifeException catch (e) {
      switch (e.code) {
        case 'wrong_picture':
          _wrong = e;
        case 'cancelled':
          break;
        default:
          _failure = e;
      }
      return null;
    }
  }

  Future<void> _findPresets(String model, Completer<void> abort, double share, {bool repeated = false}) async {
    _tried = true;
    if (await _ask(model, abort, share) case final result?) {
      final busy = (result.remove('cpu')! as num) > msFor(60) / 4;
      _doubtful = busy ? result : null;
      _store(busy ? null : {...result, if (repeated) 'repeated': true});
    }
  }

  /// A brief look. Its times replace those before, unless the GPU has another speed now.
  Future<bool> _hasChanged(String model, Completer<void> abort, double share) async {
    final result = await _ask(model, abort, share, briefly: true);
    if (result == null || result['settled'] == false) return false;
    // Against the whole test and not the look before, else small changes would never add up
    if ((_slowdown(_result!, result) - 1).abs() > _noise) return true;
    _store({..._result!, 'now': result});
    return false;
  }

  /// The whole test, now that the GPU has another speed.
  Future<void> _adapt(String model, Completer<void> abort, double share) async {
    final before = _result!;
    await _findPresets(model, abort, share);
    final after = _result;
    if (after == null || identical(after, before) || abort.isCompleted) return;
    final slowdown = _slowdown(before, after);
    final old = _presetsOf(before);
    final other = {
      for (final MapEntry(key: place, value: level) in _presetsOf(after).entries)
        if (old[place] != level) place: level,
    };
    if (slowdown.isFinite && other.isNotEmpty) _change = SpeedChange(slowdown, other);
  }

  /// How many times as long the levels take in [after] that were timed both times.
  static double _slowdown(Json before, Json after) {
    Map<String, Speed> levels(Json result) => SizeSpeeds.fromJson(_sizesOf(result).first).levels;
    final [old, now] = [levels(before), levels(after)];
    final logs = [
      for (final MapEntry(key: level, value: speed) in now.entries)
        if (old[level] case final other?) math.log(speed.meanMs / other.meanMs),
    ];
    return logs.isEmpty ? double.infinity : math.exp(logs.reduce((a, b) => a + b) / logs.length);
  }

  static Map<(int, int, Preset), String> _presetsOf(Json result) => {
    for (final size in _sizesOf(result).map(SizeSpeeds.fromJson))
      for (final fps in const [60, 120])
        for (final preset in Preset.values) (size.lines, fps, preset): size.of(preset, fps: fps),
  };

  /// Works the presets out from the times of before: what a preset may take can have changed since. The program knows the rule.
  Future<void> _renew() async {
    final result = _result, model = _models.current;
    if (result == null || model == null || identical(result, _doubtful)) return;
    try {
      final sizes = _sizesOf(result);
      final answer = await _rife.run('device.presets', {'model': model.id, 'known': jsonEncode(sizes)});
      final renewed = {
        ...result,
        'sizes': [
          for (final (i, size) in _sizesOf(answer).indexed) {...sizes[i], 'presets': size['presets']},
        ],
      };
      if (!identical(result, _result) || mapEquals(_presetsOf(result), _presetsOf(renewed))) return;
      _store(renewed);
      notifyListeners();
    } on RifeException {
      // The presets of before stay
    }
  }

  void _store(Json? result) => _preferences['speed'] = {...?_preferences['speed'] as Json?, _key!: result};

  Future<void> _measureRates(Future<void> abort) async {
    try {
      final rates = await _rife.run('device.rates', {'device': _id!}, abort: abort);
      _preferences['rates'] = {...?_preferences['rates'] as Json?, '$_computer $_version': rates..remove('ok')};
    } on RifeException {
      // The times of the levels say more, and why if they fail too
    }
  }

  /// Ends the test until the next start of the program.
  void end() {
    _over = true;
    _stop();
  }

  bool _rests = false;

  /// Whether a page wants to show [rates].
  bool _asksRates = false;

  /// Interrupts the test while nobody sees the program: a phone lowers its clock then, and the times would be those of a slower GPU. [goOn] begins again.
  void rest() {
    if (_abort == null) return;
    _rests = true;
    _stop();
  }

  void goOn() {
    if (!_rests) return;
    _rests = _tried = _looked = false;
    unawaited(run(rates: _asksRates));
  }

  void _stop() {
    if (_abort case final abort? when !abort.isCompleted) abort.complete();
  }

  /// Another model has results of its own.
  void _modelChanged() {
    final model = _models.current;
    final now = model == null ? null : '${model.id} ${model.date}';
    if (now == _model) return;
    if (_model != null) {
      _stop();
      _doubtful = null;
      _tried = _looked = false;
      _change = null;
      _wrong = _failure = null;
      _over = _computer == null;
    }
    _model = now;
    if (_asked) unawaited(_renew());
    notifyListeners();
  }

  /// The program may still answer after [dispose].
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void _show(double? progress) {
    _progress = progress;
    notifyListeners();
  }

  Future<void> _identify() async {
    try {
      final program = await _rife.run('actions', const {});
      final gpus = ((await _rife.run('device.list', const {}))['items']! as List).cast<Json>();
      final gpu = _device == null ? gpus.first : gpus.firstWhere((gpu) => gpu['id'] == _device);
      _gpu = gpu['name'] as String?;
      _driver = gpu['driver'] as String?;
      _id = gpu['id'] as String?;
      // By its number it has results of its own: without one they may be those of the processor in its place
      _computer = [gpu['uuid'], gpu['driver'], if (_device != null) 'by number'].join(' ');
      _version = program['version'] as String?;
      await _models.ready;
      _modelChanged(); // the list may have come before this test was made
      _asked = true;
      await _renew();
    } on RifeException {
      _over = true; // the same will be said about the first video that should get new frames
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _models.removeListener(_modelChanged);
    end();
    _disposed = true;
    super.dispose();
  }
}
