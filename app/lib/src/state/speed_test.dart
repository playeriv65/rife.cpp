import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'preferences.dart';

/// Finds out once per computer and model how fast it makes new frames, and which levels of the network the presets are on it. The results count for one GPU with its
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

  /// ms for a new frame of film: at 60 every second one of its 24 frames is shown and 48 are new, at 120 all are shown and 96 are new.
  static double _msFor(int fps) => 1000 / (fps == 60 ? 48 : fps - 24);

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

  Json? get _result => (_preferences['speed'] as Json?)?[_key] as Json? ?? _doubtful;

  /// For every size of picture, the smallest first; none before the test.
  List<SizeSpeeds> get sizes => [
    for (final size in (_result?['sizes'] as List? ?? const []).cast<Json>()) SizeSpeeds.fromJson(size),
  ];

  /// Those for pictures of so many [lines].
  SizeSpeeds? speedsFor(int lines) => forLines(sizes, lines, (size) => size.lines);

  /// Says that the GPU with its present driver computes wrong pictures.
  RifeException? get wrong => _wrong;
  RifeException? _wrong;

  bool _disposed = false;

  /// Nothing more is tested before the next start of the program: a video or the user ended it.
  bool _over = false;

  /// The model has been tested since the start of the program, with results or without.
  bool _tried = false;

  /// What the GPU reaches in small kernels, whatever the model; null before the test.
  Rates? get rates => switch ((_preferences['rates'] as Json?)?['$_computer $_version']) {
    final Json rates => Rates.fromJson(rates),
    _ => null,
  };

  /// Whether the GPU has the time for new frames of a level.
  static bool keepsUp(Speed speed, {int fps = 60}) => speed.p99Ms <= _msFor(fps);

  /// Tests everything once more. What is known stays until there is something new.
  Future<void> again() {
    _over = false;
    return run(again: true, rates: true);
  }

  /// Finds out what the presets are, if it is not known yet: a few seconds of work. With [rates] also what [rates] says.
  Future<void> run({bool again = false, bool rates = false}) async {
    await _known;
    await _running; // that of the model before, which ends
    await (_running = _run(again, rates));
  }

  Future<void> _run(bool again, bool withRates) async {
    final model = _models.current;
    if (_over || _key == null || model == null) return;
    final presets = again || !_tried && _result == null, small = withRates && (again || rates == null);
    if (!presets && !small) return;
    final abort = _abort = Completer();
    _show(0);
    final share = small ? 0.6 : 1.0; // of the whole time
    if (presets) {
      _tried = true;
      await _findPresets(model.id, abort, share);
    }
    if (small && !abort.isCompleted) await _measureRates(abort.future);
    _abort = null;
    _show(null);
  }

  Future<void> _findPresets(String model, Completer<void> abort, double share) async {
    try {
      final result = await _rife.run(
        'device.presets',
        {'model': model, 'device': _id!},
        onProgress: (progress) => _show(share * progress.fraction),
        abort: abort.future,
      );
      if (!abort.isCompleted) _keep(result); // else the results may be those of another model
    } on RifeException catch (e) {
      if (e.code == 'wrong_picture') _wrong = e;
    }
  }

  Future<void> _measureRates(Future<void> abort) async {
    try {
      final rates = await _rife.run('device.rates', {'device': _id!}, abort: abort);
      _preferences['rates'] = {...?_preferences['rates'] as Json?, '$_computer $_version': rates..remove('ok')};
    } on RifeException {
      // The times of the levels say more, and why if they fail too
    }
  }

  void _keep(Json result) {
    final kept = {'sizes': result['sizes']};
    _doubtful = (result['cpu_mean_ms']! as num) > _msFor(60) / 4 ? kept : null;
    _preferences['speed'] = {...?_preferences['speed'] as Json?, _key!: _doubtful == null ? kept : null};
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
      _tried = false;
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
          .firstWhere((action) => action.id == 'device.presets');
      final gpus = ((await _rife.run('device.list', const {}))['items']! as List).cast<Json>();
      final gpu = gpus.firstWhere((gpu) => gpu['id'] == (_device ?? test['device']!.defaultValue));
      _gpu = gpu['name'] as String?;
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
