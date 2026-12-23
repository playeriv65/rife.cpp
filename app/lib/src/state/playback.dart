import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../ports/player.dart';
import '../ports/app_window.dart';
import 'preferences.dart';
import 'speed_test.dart';

/// The video that plays, and whether new frames are put into it. The player starts with the first video and starts again after
/// a crash.
class Playback extends ChangeNotifier {
  final Player player;
  final AppWindow window;
  final Preferences _preferences;
  final SpeedTest speedTest;

  static const _name = 'rife.cpp';

  Future<void>? _started;
  Future<void>? _ended;
  PlayerStatus _status = const PlayerStatus();
  String? _asked;
  PlayerException? _error;
  PlayerException? _notSmooth;
  Timer? _idle;

  /// What the player was last told.
  (Quality, int)? _told;

  Playback(this.player, this.window, this._preferences, this.speedTest) {
    speedTest.addListener(_changed);
    _share();
  }

  PlayerStatus get status => _status;

  /// The last file or link that should be played.
  String? get asked => _asked;

  /// Why no video plays.
  PlayerException? get error => _error;

  /// Why the video that plays gets no new frames although it should.
  PlayerException? get notSmooth => _notSmooth;

  /// Milliseconds per new frame, one value for every second of the last minute.
  final List<double> times = [];

  /// Whether new frames are wanted.
  bool get smooth => _preferences['smooth'] != false;
  set smooth(bool on) {
    _preferences['smooth'] = on;
    _notSmooth = null;
    _changed();
  }

  /// The quality that the user chose; null: the recommended one.
  Quality? get chosen => Quality.of(_preferences['quality']);
  set chosen(Quality? quality) {
    _preferences['quality'] = quality?.name;
    _changed();
  }

  /// Frames per second with new frames: 60, or 120 if the user chose that and the screen shows it evenly.
  int get fps => _preferences['fps'] == 120 && _status.suits120 ? 120 : 60;
  set fps(int fps) {
    _preferences['fps'] = fps;
    _changed();
  }

  Quality? get recommended => speedTest.recommended(_status.width, _status.height, fps: fps);

  /// The best quality that may be used. Before the speed test it is not limited: the filter times itself and takes a faster one
  /// where it has to.
  Quality get quality => chosen ?? recommended ?? Quality.best;

  /// Plays a file or a link.
  Future<void> open(String address, {Duration start = Duration.zero}) async {
    _error = null;
    _asked = address;
    try {
      await (_started ??= _start());
      await player.open(address, start: start);
    } on PlayerException catch (e) {
      _started = null;
      _error = e;
      notifyListeners();
    }
  }

  /// Plays the video on that the player crashed with.
  Future<void> resume() => open(_status.address!, start: _status.position);

  /// For the time in which something else takes the place of the picture.
  Future<void> pause() async {
    if (_status.playing) await player.pause();
  }

  Future<void> quit() async {
    speedTest.stop();
    _idle?.cancel();
    await player.quit();
    await _ended;
  }

  Future<void> _start() async {
    final picture = await window.createPicture();
    if (picture == null) throw const PlayerException('no_window', '');
    final ended = Completer<void>();
    _ended = ended.future;
    (await player.start(picture)).listen(
      (status) {
        if (status.fullScreen != _status.fullScreen) window.setFullScreen(status.fullScreen);
        if (status.title != _status.title) window.setTitle(status.title.isEmpty ? _name : '${status.title} – $_name');
        if (status.address != _status.address) {
          _notSmooth = null;
          times.clear();
        }
        if (status.smoothing case final smoothing? when status.position != _status.position) {
          times.add(smoothing.meanMs);
          if (times.length > 60) times.removeAt(0);
        }
        _status = status;
        _changed();
      },
      onError: (Object error) {
        switch (error as PlayerException) {
          case PlayerException(code: 'not_smooth'):
            _notSmooth = error;
          default:
            _error = error;
        }
        notifyListeners();
      },
      onDone: () {
        _started = _told = null;
        if (_status.fullScreen) window.setFullScreen(false);
        ended.complete();
      },
    );
  }

  void _changed() {
    // The size of the video decides about the quality, so it is known first
    final wanted = smooth && speedTest.wrong == null && _status.width > 0 ? (quality, fps) : null;
    if (wanted != _told && _started != null && _error == null) {
      _told = wanted;
      player.smooth(wanted?.$1, fps: fps);
    }
    _share();
    notifyListeners();
  }

  /// The speed test and a video would slow each other down: the test waits until nothing plays.
  void _share() {
    if (_status.playing && _error == null) {
      speedTest.stop();
      _idle?.cancel();
      _idle = null;
    } else {
      _idle ??= Timer(const Duration(seconds: 3), speedTest.run);
    }
  }

  @override
  void dispose() {
    _idle?.cancel();
    speedTest.removeListener(_changed);
    super.dispose();
  }
}
