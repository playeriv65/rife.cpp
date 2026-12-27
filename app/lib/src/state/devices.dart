import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/device.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'preferences.dart';
import 'speed_test.dart';

/// The GPUs of this computer, what they have and how fast they are.
class Devices extends ChangeNotifier {
  final Rife _rife;
  final Preferences _preferences;
  final Models _models;

  /// That of [used].
  final SpeedTest speedTest;
  final Map<Device, SpeedTest> _others = {};

  /// A whole test has ended with results.
  final void Function(SpeedTest test)? _onTested;

  Devices(this._rife, this._preferences, this._models, {this._onTested})
    : speedTest = SpeedTest(_rife, _preferences, _models, onTested: _onTested) {
    _loading = _load();
    speedTest.addListener(_tested);
  }

  /// The best one first.
  List<Device> get all => _all;
  List<Device> _all = const [];

  /// The one that computes where nobody has chosen, for the tools and the player: the first one, or the processor in place of a GPU that computes wrong pictures.
  Device? get used => speedTest.processor ? _all.where((device) => device.isProcessor).firstOrNull : _all.firstOrNull;

  /// Whoever shows [used] has to know when the test makes it another one.
  void _tested() {
    if (_shown == used) return;
    _shown = used;
    notifyListeners();
  }

  Device? _shown;

  /// Why there is none.
  RifeException? get failure => _failure;
  RifeException? _failure;

  /// The one that is looked at.
  Device? get chosen => _chosen ?? used;
  Device? _chosen;
  set chosen(Device? device) {
    _chosen = device;
    notifyListeners();
  }

  SpeedTest testOf(Device device) => device == used
      ? speedTest
      : _others.putIfAbsent(
          device,
          () =>
              SpeedTest(_rife, _preferences, _models, device: device.id, onTested: _onTested)
                ..addListener(notifyListeners),
        );

  /// That which [test] is about.
  Device? deviceOf(SpeedTest test) =>
      test == speedTest ? used : _others.entries.where((other) => other.value == test).firstOrNull?.key;

  late final Future<void> _loading;
  Future<void> get loading => _loading;

  /// The page about them is there, which shows more than the player needs.
  Future<void> measureRates() async {
    await _loading;
    if (_disposed) return;
    if (chosen case final device?) testOf(device).run(rates: true);
  }

  /// Ends the tests of the GPUs that the player does not use; it ends the other one itself.
  void endOthers() {
    for (final test in _others.values) {
      test.end();
    }
  }

  /// After something about the first GPU has changed.
  Future<void> lookAgain() async {
    try {
      final first = Device.fromJson(await _describe(_all.first.id));
      if (_chosen == _all.first) _chosen = first;
      _all = [first, ..._all.skip(1)];
      notifyListeners();
    } on RifeException {
      // What is known stays
    }
  }

  Future<void> _load() async {
    try {
      final items = ((await _rife.run('device.list', const {}))['items']! as List).cast<Json>();
      _all = [for (final item in items) Device.fromJson(await _describe(item['id']! as String))];
      if (_all.isEmpty) _failure = const RifeException('no_device', '');
    } on RifeException catch (e) {
      _failure = e;
    }
    notifyListeners();
  }

  /// Matrix units that nobody has tried on such a GPU compute their picture first, in a process that may crash or hang at it.
  /// What came of it is remembered.
  Future<Json> _describe(String device) async {
    final json = await _rife.run('device.describe', {'device': device});
    if (json['untried'] == null) return json;
    try {
      await _rife.run('device.try', {'device': device});
    } on RifeException {
      // The plain kernels stay
    }
    return _rife.run('device.describe', {'device': device});
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    for (final test in [speedTest, ..._others.values]) {
      test.dispose();
    }
    super.dispose();
  }
}
