import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/found_player.dart';
import '../model/smoothing.dart';
import '../ports/rife.dart';
import 'models.dart';
import 'speed_test.dart';

/// What a check of a player found: so many new frames, or why there were none.
typedef Checked = ({int newFrames, RifeException? failure});

/// The players of the user on this computer, and new frames in them.
class Players extends ChangeNotifier {
  final Rife _rife;
  final Models _models;
  final SpeedTest _speedTest;
  Players(this._rife, this._models, this._speedTest);

  /// null before the first look.
  List<FoundPlayer>? get all => _all;
  List<FoundPlayer>? _all;

  /// Folders that the user has shown, where nobody would look.
  final Set<String> _shown = {};

  /// Whether nothing was found in the last one.
  bool get nothingThere => _nothingThere;
  bool _nothingThere = false;

  /// Why the list could not be made.
  RifeException? get failure => _failure;
  RifeException? _failure;

  final Map<String, Checked> _checked = {};
  Checked? checkOf(FoundPlayer player) => _checked[player.id];

  /// The folder of the player that something is being done with.
  String? get busy => _busy;
  String? _busy;

  Future<void> look() async {
    try {
      final found = <String, FoundPlayer>{};
      for (final folder in [null, ..._shown]) {
        for (final player in await _list(folder)) {
          found[player.id] = player;
        }
      }
      _all = [...found.values];
      _failure = null;
    } on RifeException catch (e) {
      _failure = e;
    }
    notifyListeners();
  }

  Future<void> lookIn(String folder) async {
    try {
      _nothingThere = (await _list(folder)).isEmpty;
      if (!_nothingThere) _shown.add(folder);
    } on RifeException {
      _nothingThere = true;
    }
    await look();
  }

  Future<List<FoundPlayer>> _list(String? folder) async => [
    for (final item in ((await _rife.run('player.list', {'folder': ?folder}))['items']! as List).cast<Json>())
      FoundPlayer.fromJson(item),
  ];

  Map<String, Object> _arguments(FoundPlayer player, Preset preset, {required bool always}) => {
    'player': player.id,
    'model': ?_models.current?.id,
    'level': preset.name,
    'start': always ? 'always' : 'key',
    if (_speedTest.measured case final sizes when sizes.isNotEmpty) 'known': jsonEncode(sizes),
  };

  /// What setting it up would change; nothing is written.
  Future<List<FileChange>> planSetup(FoundPlayer player, Preset preset, {required bool always}) async =>
      FileChange.listOf(await _rife.run('player.setup', _arguments(player, preset, always: always), dryRun: true));

  Future<List<FileChange>> planRestore(FoundPlayer player) async =>
      FileChange.listOf(await _rife.run('player.restore', {'player': player.id}, dryRun: true));

  /// Sets it up and lets it show that it works.
  Future<void> setUp(FoundPlayer player, Preset preset, {required bool always}) => _with(player, () async {
    await _rife.run('player.setup', _arguments(player, preset, always: always));
    await look();
    await _check(player);
  });

  Future<void> restore(FoundPlayer player) => _with(player, () => _rife.run('player.restore', {'player': player.id}));

  Future<void> check(FoundPlayer player) => _with(player, () => _check(player));

  Future<void> _check(FoundPlayer player) async {
    _speedTest.end(); // it would need the GPU at the same time
    final result = await _rife.run('player.check', {'player': player.id});
    _checked[player.id] = (newFrames: result['new_frames']! as int, failure: null);
  }

  Future<void> _with(FoundPlayer player, Future<void> Function() work) async {
    if (_busy != null) return;
    _busy = player.id;
    _checked.remove(player.id);
    notifyListeners();
    try {
      await work();
    } on RifeException catch (e) {
      _checked[player.id] = (newFrames: 0, failure: e);
    }
    _busy = null;
    await look();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
