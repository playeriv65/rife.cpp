import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/player_status.dart';
import '../ports/player.dart';
import '../ports/video_area.dart';

/// The video that plays. The player starts with the first one and starts again after a crash.
class Playback extends ChangeNotifier {
  final Player player;
  final VideoArea area;
  Future<void>? _started;
  Future<void>? _ended;
  PlayerStatus _status = const PlayerStatus();
  PlayerException? _error;

  Playback(this.player, this.area);

  PlayerStatus get status => _status;

  /// Why the last video does not play.
  PlayerException? get error => _error;

  /// Plays a file or a link.
  Future<void> open(String address, {Duration start = Duration.zero}) async {
    _error = null;
    try {
      await (_started ??= _start());
      await player.open(address, start: start);
    } on PlayerException catch (e) {
      _started = null;
      _fail(e);
    }
  }

  /// Plays the video on that the player crashed with.
  Future<void> resume() => open(_status.address!, start: _status.position);

  Future<void> quit() async {
    await player.quit();
    await _ended;
  }

  Future<void> _start() async {
    final window = await area.create();
    if (window == null) throw const PlayerException('no_window', '');
    final ended = Completer<void>();
    _ended = ended.future;
    (await player.start(window)).listen(
      (status) {
        if (status.fullScreen != _status.fullScreen) area.setFullScreen(status.fullScreen);
        _status = status;
        notifyListeners();
      },
      onError: (Object error) => _fail(error as PlayerException),
      onDone: () {
        _started = null;
        if (_status.fullScreen) area.setFullScreen(false);
        ended.complete();
      },
    );
  }

  void _fail(PlayerException error) {
    _error = error;
    notifyListeners();
  }
}
