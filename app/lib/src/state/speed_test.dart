import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'preferences.dart';

/// For every quality that a size of video has.
typedef Speeds = Map<Quality, Speed>;

/// Finds out once per computer and model how fast it makes new frames, and which quality suits it. The results count for one GPU with its
/// driver, one model and one version of the program; when any of them changes the test runs again. It keeps the GPU busy, so it
/// never runs beside a video: what one interrupts waits for the next start of the program.
class SpeedTest extends ChangeNotifier {
  final Rife _rife;
  final Preferences _preferences;
  final Models _models;

  /// The GPU, by its number; null: the one that is used where none is chosen.
  final String? _device;
  SpeedTest(this._rife, this._preferences, this._models, {this._device}) {
    _known = _identify();
    _models.addListener(_modelChanged);
  }

  /// Done when it is clear which results are those of this computer.
  late final Future<void> _known;

  /// The sizes that are tested, by their number of lines. A video uses the results of the next larger one.
  static const sizes = {1080: 1920, 2160: 3840};

  /// The time for a new frame of film: at 60 every second one of its 24 frames is shown and 48 are new, at 120 all are shown
  /// and 96 are new.
  static double _msFor(int fps) => 1000 / (fps == 60 ? 48 : fps - 24);

  /// Of the time; the rest is for the player, other programs and a GPU that gets warm.
  static const _share = 0.6;

  /// The GPU with its driver, and the version of the program.
  String? _computer, _version;
  String? _model;
  String? get _key => _computer == null || _model == null ? null : '$_computer $_model $_version';
  String? _gpu, _driver;

  /// The name of the tested GPU.
  String? get gpu => _gpu;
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

  /// Results of a busy computer: forgotten with the program, and the test runs again at its next start.
  final Json _doubtful = {};

  /// Whether the computer had other work while it was tested.
  bool get busy => _doubtful.isNotEmpty;

  Json get _kept => (_preferences['speed'] as Json?)?[_key] as Json? ?? {};
  Json get _results => {..._doubtful, ..._kept};

  /// Says that the GPU with its present driver computes wrong pictures.
  RifeException? get wrong => _wrong;
  RifeException? _wrong;

  bool _disposed = false;

  /// Nothing more is tested before the next start of the program.
  bool _over = false;

  /// What the GPU reaches in small kernels, whatever the model; null before the test.
  Rates? get rates => switch ((_preferences['rates'] as Json?)?['$_computer $_version']) {
    final Json rates => Rates.fromJson(rates),
    _ => null,
  };

  double _pixelsOf(int lines) => (sizes[lines]! * lines).toDouble();
  Speeds? speedsAt(int lines) => speeds(_pixelsOf(lines));
  Quality? recommendedAt(int lines) => recommended(_pixelsOf(lines));

  /// The times for new frames of so many [pixels], or null before the test. Between the tested sizes they grow with the pixels.
  Speeds? speeds(double pixels) {
    final [hd, uhd] = [for (final MapEntry(:key, :value) in sizes.entries) (key * value).toDouble()];
    final [small, large] = [for (final lines in sizes.keys) _results['$lines'] as Json?];
    final way = ((pixels - hd) / (uhd - hd)).clamp(0.0, 1.0);
    if (small == null || large == null && way > 0) return null;
    // A better quality is never less work. Where its time is a little shorter, something disturbed the other one
    final speeds = <Quality, Speed>{};
    for (final quality in Quality.values) {
      final speed = switch ((small[quality.name], large?[quality.name])) {
        (final Json a, final Json b) => Speed.fromJson(a).towards(Speed.fromJson(b), way),
        (final Json a, null) when way < 1 => Speed.fromJson(a),
        (null, final Json b) when way > 0 => Speed.fromJson(b),
        _ => null,
      };
      if (speed != null) speeds[quality] = speed.atLeast(speeds.values.lastOrNull);
    }
    return speeds;
  }

  /// The best quality that leaves the GPU enough rest at [fps], or null before the test. The test plays 60: at 120 a new
  /// frame costs a little less, as more of them share the work of the network.
  Quality? recommended(double pixels, {int fps = 60}) {
    final speeds = this.speeds(pixels);
    if (speeds == null) return null;
    final fits = speeds.keys.where((quality) => speeds[quality]!.gpuP95Ms <= _share * _msFor(fps));
    return Quality.values.lastWhere(fits.contains, orElse: () => Quality.values.firstWhere(speeds.containsKey));
  }

  /// Whether the GPU has the time for new frames of this quality.
  static bool keepsUp(Speed speed, {int fps = 60}) => speed.gpuP95Ms <= _msFor(fps);

  /// Tests everything once more. What is known stays until there is something new.
  Future<void> again() {
    _over = false;
    return run(again: true);
  }

  /// Tests what is not known yet, about 20 seconds of work.
  Future<void> run({bool again = false}) async {
    await _known;
    await _running; // that of the model before, which ends
    await (_running = _run(again));
  }

  Future<void> _run(bool again) async {
    final missing = [
      for (final lines in sizes.keys)
        if (again || !_results.containsKey('$lines')) lines,
    ];
    final model = _models.current;
    if (_over || _key == null || model == null || !again && rates != null && missing.isEmpty) return;
    _over = true;
    final abort = _abort = Completer();
    _show(0);
    final begin = again || rates == null ? 0.1 : 0.0; // of the whole time
    if (begin > 0) await _measureRates(abort.future);
    try {
      for (final (i, lines) in missing.indexed) {
        if (abort.isCompleted) break;
        final result = await _rife.run(
          'device.benchmark',
          {'model': model.id, 'device': _id!, 'width': sizes[lines]!, 'height': lines, 'seconds': 1},
          onProgress: (progress) => _show(begin + (1 - begin) * (i + progress.fraction) / missing.length),
          abort: abort.future,
        );
        if (abort.isCompleted) break; // the results may be those of another model
        _note('$lines', result);
        _keep(lines, {
          for (final item in (result['items']! as List).cast<Json>()) item['quality']! as String: Speed.fromJson(item),
        });
      }
    } on RifeException catch (e) {
      if (e.code != 'cancelled') _note('error', '$e');
      if (e.code == 'wrong_picture') _wrong = e;
    }
    _abort = null;
    _show(null);
  }

  /// Keeps the last test as the program gave it, for a report: [_keep] has only what the panel needs.
  void _note(String name, Object result) {
    final before = _preferences['benchmark'] as Json?;
    final of = {'device': _gpu, 'driver': _driver, 'model': _model, 'engine': _version};
    final same = of.keys.every((key) => before?[key] == of[key]);
    _preferences['benchmark'] = {...of, if (same && name != 'error') ...?before?..remove('error'), name: result};
  }

  Future<void> _measureRates(Future<void> abort) async {
    try {
      final rates = await _rife.run('device.rates', {'device': _id!}, abort: abort);
      _preferences['rates'] = {...?_preferences['rates'] as Json?, '$_computer $_version': rates..remove('ok')};
    } on RifeException {
      // The times of the levels say more, and why if they fail too
    }
  }

  void _keep(int lines, Map<String, Speed> speeds) {
    final times = {for (final MapEntry(:key, :value) in speeds.entries) key: value.toJson()};
    if (speeds.values.any((speed) => speed.cpuMs > _msFor(60) / 4)) {
      _doubtful['$lines'] = times;
      return;
    }
    _doubtful.remove('$lines');
    _preferences['speed'] = {
      ...?_preferences['speed'] as Json?,
      _key!: {..._kept, '$lines': times},
    };
  }

  /// Ends the test until the next start of the program; the sizes that are finished stay known.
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
      _doubtful.clear();
      _wrong = null;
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
          .firstWhere((action) => action.id == 'device.benchmark');
      final gpus = ((await _rife.run('device.list', const {}))['items']! as List).cast<Json>();
      final gpu = gpus.firstWhere((gpu) => gpu['id'] == (_device ?? test['device']!.defaultValue));
      _gpu = gpu['name'] as String?;
      _driver = gpu['driver'] as String?;
      _id = gpu['id'] as String?;
      _computer = '${gpu['uuid']} ${gpu['driver']}';
      _version = program['version'] as String?;
      await _models.ready;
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
