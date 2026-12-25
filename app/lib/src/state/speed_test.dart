import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'preferences.dart';

/// Finds out once per computer and model how fast it makes new frames, and which levels of the network the presets are on it. The results count for one GPU with its
/// driver, one model and one version of the program; when any of them changes the test runs again. Computers lower their clock and people change settings, so
/// every later start takes a brief look: it renews the times of 1080p, and where the GPU has another speed now the whole test follows. It keeps the GPU busy, so it
/// never runs beside a video: what one interrupts waits for the next start of the program.
class SpeedTest extends ChangeNotifier {
  final Rife _rife;
  final Preferences _preferences;
  final Models _models;

  /// The GPU, by its number; null: the one that is used where none is chosen.
  final String? _device;
  final DateTime Function() _clock;
  SpeedTest(this._rife, this._preferences, this._models, {this._device, this._clock = DateTime.now}) {
    _known = _identify();
    _models.addListener(_modelChanged);
  }

  /// Done when it is clear which results are those of this computer.
  late final Future<void> _known;

  /// The size of picture that [stateOf] is about, and a brief look.
  static const lines = 1080;

  /// Times of the same GPU in the same state differ by less than this share.
  static const _noise = 0.15;

  /// ms for a new frame of film: at 60 every second one of its 24 frames is shown and 48 are new, at 120 all are shown and 96 are new.
  static double msFor(int fps) => 1000 / (fps == 60 ? 48 : fps - 24);

  /// The GPU with its driver, and the version of the program.
  String? _computer, _version;
  String? _model;
  String? get _key => _computer == null || _model == null ? null : '$_computer $_model $_version';
  String? _gpu;

  /// The name of the tested GPU.
  String? get gpu => _gpu;
  String? _id;

  /// The tested model with its date.
  String? get model => _model;
  Completer<void>? _abort;
  Future<void>? _running;
  double? _progress;

  /// 0 to 1 while the test runs.
  double? get progress => _progress;

  /// The results of a busy computer: forgotten with the program, and the test runs again at its next start.
  Json? _doubtful;

  /// Whether the computer had other work while it was tested.
  bool get busy => _doubtful != null;

  /// `sizes`, `rates` and `at` of the whole test, and in `now` the same of the last brief look after it.
  Json? get _result => (_preferences['speed'] as Json?)?[_key] as Json? ?? _doubtful;
  Json? get _latest => _result?['now'] as Json? ?? _result;
  static List<Json> _sizesOf(Json? result) => (result?['sizes'] as List? ?? const []).cast<Json>();

  /// For every size of picture, the smallest first; none before the test.
  List<SizeSpeeds> get sizes => [
    for (final size in _sizesOf(_result))
      SizeSpeeds.fromJson({
        ...size,
        'items': [
          ...size['items']! as List,
          for (final newer in _sizesOf(_result?['now'] as Json?))
            if (newer['lines'] == size['lines']) ...newer['items']! as List,
        ],
      }),
  ];

  /// What memory and arithmetic of the GPU reached when it was last looked at, and when that was.
  Rates? get now => switch (_latest?['rates']) {
    final Json rates => Rates.fromJson(rates),
    _ => null,
  };
  DateTime? get at => DateTime.tryParse('${_latest?['at']}');

  /// How many times as long as before the GPU takes for a frame, when that has changed the presets at this start.
  double? get change => _change;
  double? _change;

  /// What the test that runs has said so far: compiled and needed kernels of levels, and the size [lines].
  Json? _kernels, _found;

  /// Whether the whole test is over with [lines] and goes on with larger pictures.
  bool get timesOtherSizes =>
      _whole &&
      _found != null &&
      [
        for (final fps in const [60, 120])
          for (final preset in Preset.values) (preset, fps),
      ].every((one) => SizeSpeeds.fromJson(_found!).foundOf(one.$1, fps: one.$2) != null);
  bool _whole = false;

  /// Whether the kernels and times are those of this start.
  bool _looked = false;

  PresetState stateOf(Preset preset, {int fps = 60}) {
    PresetState state(Readiness readiness, {SizeSpeeds? size, SizeSpeeds? newer, (int, int)? kernels}) {
      final level = size?.foundOf(preset, fps: fps) ?? _models.current?.levelsFor(lines)?.presets[preset];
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
    if (_progress == null) {
      return state(known != null && (_looked || _over) ? Readiness.ready : Readiness.waiting, size: known);
    }
    final found = _found == null ? null : SizeSpeeds.fromJson(_found!);
    if (found?.foundOf(preset, fps: fps) != null) {
      // A brief look keeps the presets, or the whole test follows
      return state(Readiness.ready, size: _whole ? found : known, newer: found);
    }
    final counts = _kernels?['test_picture'] ?? _kernels?[_models.current?.levelsFor(lines)?.presets[preset]];
    return switch (counts) {
      [final int done, final int needed] when done < needed => state(
        Readiness.compiling,
        size: known,
        kernels: (done, needed),
      ),
      null when _kernels == null => state(Readiness.waiting, size: known),
      [_, 0] => state(Readiness.waiting, size: known),
      _ => state(Readiness.measuring, size: known),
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
  Json? get _allRates => (_preferences['rates'] as Json?)?['$_computer $_version'] as Json?;

  /// Whether the GPU has the time for new frames of a level.
  static bool keepsUp(Speed speed, {int fps = 60}) => speed.p99Ms <= msFor(fps);

  /// Tests the presets once more, and with [rates] everything. What is known stays until there is something new.
  Future<void> again({bool rates = true}) {
    _over = false;
    return run(again: true, rates: rates);
  }

  /// Finds out what the presets are, or looks whether that still holds: a few seconds of work, once per start. With [rates] also what [rates] says.
  Future<void> run({bool again = false, bool rates = false}) async {
    await _known;
    await _running; // that of the model before, which ends
    await (_running = _run(again, rates));
  }

  Future<void> _run(bool again, bool withRates) async {
    final model = _models.current;
    if (_over || _key == null || model == null) return;
    final presets = again || !_tried && _result == null, look = !presets && !_looked && _result != null;
    final small = withRates && (again || _allRates == null);
    if (!presets && !look && !small) return;
    final abort = _abort = Completer();
    _show(0);
    final share = small ? 0.6 : 1.0; // of the whole time
    if (presets) {
      _change = null;
      await _findPresets(model.id, abort, share);
    }
    if (look && await _hasChanged(model.id, abort, share)) await _adapt(model.id, abort, share);
    if (small && !abort.isCompleted) await _measureRates(abort.future);
    _abort = null;
    _kernels = _found = null;
    _show(null);
  }

  Future<Json?> _ask(String model, Completer<void> abort, double share, {bool briefly = false}) async {
    _kernels = _found = _wrong = _failure = null;
    _whole = !briefly;
    try {
      final result = await _rife.run(
        'device.presets',
        {'model': model, 'device': _id!, if (briefly) 'extent': 'brief'},
        onProgress: (progress) => _show(share * progress.fraction),
        onFields: (fields) {
          _kernels = fields['kernels'] as Json?;
          _found = fields['size'] as Json?;
          notifyListeners();
        },
        abort: abort.future,
      );
      if (abort.isCompleted) return null; // the results may be those of another model
      _looked = true;
      return {
        'sizes': result['sizes'],
        'rates': ?result['rates'],
        'at': _clock().toIso8601String(),
        'cpu': ?result['cpu_mean_ms'],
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

  Future<void> _findPresets(String model, Completer<void> abort, double share) async {
    _tried = true;
    if (await _ask(model, abort, share) case final result?) {
      final busy = (result.remove('cpu')! as num) > msFor(60) / 4;
      _doubtful = busy ? result : null;
      _store(busy ? null : result);
    }
  }

  /// A brief look. Its times replace those before, unless the GPU has another speed now.
  Future<bool> _hasChanged(String model, Completer<void> abort, double share) async {
    final result = await _ask(model, abort, share, briefly: true);
    if (result == null) return false;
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
    if (slowdown.isFinite && !mapEquals(_presetsOf(before), _presetsOf(after))) _change = slowdown;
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

  static Map<Object, String> _presetsOf(Json result) => {
    for (final size in _sizesOf(result).map(SizeSpeeds.fromJson))
      for (final fps in const [60, 120])
        for (final preset in Preset.values) (size.lines, fps, preset): size.of(preset, fps: fps),
  };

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
      final test = [for (final action in program['actions']! as List) RifeAction.fromJson(action as Json)]
          .firstWhere((action) => action.id == 'device.presets');
      final gpus = ((await _rife.run('device.list', const {}))['items']! as List).cast<Json>();
      final gpu = gpus.firstWhere((gpu) => gpu['id'] == (_device ?? test['device']!.defaultValue));
      _gpu = gpu['name'] as String?;
      _id = gpu['id'] as String?;
      _computer = '${gpu['uuid']} ${gpu['driver']}';
      _version = program['version'] as String?;
      await _models.ready;
      _asked = true;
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
