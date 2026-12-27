import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/device.dart';
import '../ports/rife.dart';
import 'devices.dart';
import 'models.dart';
import 'preferences.dart';

/// Finds the fastest way to compute on the GPU of the player and the tools, when a person asks for it; the program keeps it.
class Tuning extends ChangeNotifier {
  final Rife _rife;
  final Preferences _preferences;
  final Models _models;
  final Devices _devices;

  Tuning(this._rife, this._preferences, this._models, this._devices) {
    _devices.addListener(notifyListeners);
  }

  /// The GPU, if the engine runs there. For the processor there is nothing to choose from.
  Device? get _gpu => switch (_devices.all.firstOrNull) {
    final gpu? when gpu.missing == null && !gpu.isProcessor => gpu,
    _ => null,
  };
  bool get possible => _gpu != null && _models.current != null;
  Tuned? get result => _gpu?.tuned;

  /// 0 to 1 while it runs.
  double? get progress => _progress;
  double? _progress;

  /// Why the last one changed nothing.
  RifeException? get failure => _failure;
  RifeException? _failure;
  Completer<void>? _abort;

  static const _dismissed = 'tuning_dismissed';
  List<Object?> get _seen => _preferences[_dismissed] as List? ?? const [];

  /// Whether to say that there is something to gain: once per GPU, until it is tuned or somebody has seen enough of it.
  bool get reminds => possible && result == null && _progress == null && !_seen.contains(_gpu!.uuid);
  void dismiss() {
    _preferences[_dismissed] = [..._seen, _gpu!.uuid];
    notifyListeners();
  }

  Future<void> run() async {
    if (!possible || _abort != null) return;
    _devices.speedTest.end();
    final abort = _abort = Completer();
    _failure = null;
    _show(0);
    await _change(
      'device.tune',
      {'model': _models.current!.id},
      onProgress: (progress) => _show(progress.fraction),
      abort: abort.future,
    );
    _abort = null;
    _show(null);
  }

  /// A film or a job needs the GPU, or the person has enough: everything stays as it was.
  void cancel() {
    if (_abort case final abort? when !abort.isCompleted) abort.complete();
  }

  Future<void> reset() => _change('device.untune', const {});

  Future<void> _change(
    String action,
    Map<String, Object> arguments, {
    void Function(RunProgress)? onProgress,
    Future<void>? abort,
  }) async {
    try {
      await _rife.run(action, {...arguments, 'device': _gpu!.id}, onProgress: onProgress, abort: abort);
      if (!_disposed) unawaited(_devices.speedTest.again(rates: false)); // the times of before are not those of now
    } on RifeException catch (e) {
      if (e.code != 'cancelled') _failure = e;
    }
    await _devices.lookAgain();
  }

  void _show(double? progress) {
    _progress = progress;
    notifyListeners();
  }

  /// The program may still answer after [dispose].
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _devices.removeListener(notifyListeners);
    cancel();
    _disposed = true;
    super.dispose();
  }
}
