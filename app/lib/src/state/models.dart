import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/network.dart';
import '../ports/rife.dart';
import 'preferences.dart';

/// The networks on this computer and those that can be downloaded, and the one that the player uses.
class Models extends ChangeNotifier {
  final Rife _rife;
  final Preferences _preferences;

  /// Called when a model came or went.
  final void Function() _onInstalled;
  Models(this._rife, this._preferences, this._onInstalled) {
    ready = _load();
  }

  /// Done when it is known what is on this computer.
  late final Future<void> ready;
  bool _loaded = false;
  bool get loaded => _loaded;

  String? _standard;
  List<Network> _all = const [];

  /// First those on this computer. The others only after [refresh].
  List<Network> get all => _all;

  /// The one that the user chose, or that of the program; null if there is none.
  Network? get current {
    Network? here(Object? id) => _all.where((model) => model.id == id && model.file != null).firstOrNull;
    return here(_preferences['model']) ?? here(_standard);
  }

  void use(Network model) {
    _preferences['model'] = model.id == _standard ? null : model.id;
    notifyListeners();
  }

  /// Whether GitHub did not answer: the list is the one that came with the program.
  bool get offline => _offline;
  bool _offline = false;

  bool _asked = false;

  /// Asks this computer once more: the player has read the network, which says what levels it has.
  Future<void> again() => _list();

  /// Asks GitHub what there is. Only the page with the list does that.
  Future<void> refresh() async {
    _asked = true;
    await ready;
    await _list();
  }

  final Map<String, Completer<void>> _aborts = {};
  final Map<String, double> _progress = {};
  final Map<String, RifeException> _errors = {};

  /// 0 to 1 while the model is downloaded.
  double? progress(Network model) => _progress[model.id];

  /// Why the last thing that was tried with the model failed.
  RifeException? error(Network model) => _errors[model.id];

  Future<void> download(Network model) async {
    final abort = _aborts[model.id] = Completer();
    _progress[model.id] = 0;
    await _change(model, () async {
      await _rife.run(
        'model.download',
        {'model': model.id},
        replace: true, // it is an update then
        abort: abort.future,
        onProgress: (progress) {
          _progress[model.id] = progress.fraction;
          notifyListeners();
        },
      );
    });
  }

  void cancel(Network model) {
    if (_aborts[model.id] case final abort? when !abort.isCompleted) abort.complete();
  }

  /// Ends all downloads.
  void cancelAll() => _all.forEach(cancel);

  Future<void> remove(Network model) => _change(model, () => _rife.run('model.remove', {'model': model.id}));

  Future<void> _change(Network model, Future<void> Function() change) async {
    _errors.remove(model.id);
    notifyListeners();
    try {
      await change();
      await _list();
      _onInstalled();
    } on RifeException catch (e) {
      if (e.code != 'cancelled') _errors[model.id] = e;
    }
    _aborts.remove(model.id);
    _progress.remove(model.id);
    notifyListeners();
  }

  Future<void> _load() async {
    try {
      final program = await _rife.run('actions', const {});
      _standard =
          [for (final action in program['actions']! as List) RifeAction.fromJson(action as Json)]
                  .firstWhere((action) => action.id == 'device.presets')['model']!
                  .defaultValue
              as String?;
      await _list();
    } on RifeException {
      // Every action that needs a model will say the same
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _list() async {
    final result = await _rife.run('model.list', {if (_asked) 'which': 'all'});
    _all = [for (final item in result['items']! as List) Network.fromJson(item as Json)];
    _offline = result.containsKey('not_refreshed');
    notifyListeners();
  }
}
