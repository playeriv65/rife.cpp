import 'package:fake_async/fake_async.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/log.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/playback.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/state/speed_test.dart';

import 'memory_handheld.dart';
import 'memory_player.dart';
import 'memory_rife.dart';

/// A [Playback] with a player that does what the test says, and time that passes when the test wants it. No program, no window, no waiting.
class PlaybackBench {
  final player = MemoryPlayer();
  final window = MemoryWindow();
  final rife = MemoryRife();
  late final Playback playback;
  final FakeAsync time;
  int _videos = 0;
  int _second = 0;
  var _status = const PlayerStatus();
  var _media = const Media();

  PlaybackBench(this.time, {MemoryHandheld? handheld, Log? log}) {
    late Preferences preferences;
    Preferences.load(MemoryStore()).then((p) => preferences = p);
    time.flushMicrotasks();
    final models = Models(rife, preferences, () {});
    playback = Playback(
      player,
      window,
      preferences,
      SpeedTest(rife, preferences, models),
      models,
      handheld: handheld,
      log: log,
    );
    time.flushMicrotasks();
  }

  void _report({
    double sourceFps = 24,
    int height = 1080,
    Smoothing? smoothing,
    bool enough = false,
    double? shown,
    bool paused = false,
    bool ended = false,
  }) {
    _status = PlayerStatus(
      address: 'v$_videos',
      width: height * 16 ~/ 9,
      height: height,
      position: Duration(seconds: _second),
      sourceFps: sourceFps,
      fps: smoothing == null ? sourceFps : 60,
      screen: const Screen(width: 2560, height: 1440, rate: 60),
      smoothing: smoothing,
      enough: enough,
      shown: shown,
      paused: paused,
      ended: ended,
      duration: const Duration(minutes: 10),
      media: _media,
    );
    player.status!.add(_status);
  }

  /// Nothing moves before the video is open.
  void _again({bool paused = false, bool ended = false, bool lost = false}) => _report(
    sourceFps: _status.sourceFps,
    height: _status.height,
    smoothing: lost ? null : _status.smoothing,
    enough: _status.enough,
    paused: paused,
    ended: ended,
  );

  /// The video plays, and the player says this about it.
  void plays(Media media) {
    _media = media;
    _second++;
    _report();
    time.flushMicrotasks();
  }

  /// What can come from outside, by name.
  ///
  /// open: another video is opened. found: its pictures are known. made, late: new frames are made, and all or too few of them
  /// reach the screen. enough: it has enough frames. sound: it has no pictures. lost: the plugin says nothing for a moment.
  /// wait: six minutes pass. fails: the filter stops. ended: mpv is gone.
  void happens(String event) {
    if (event != 'open' && (_status.address != null || event != 'pause')) _second++;
    const made = Smoothing(quality: Quality.high, meanMs: 5, p95Ms: 6);
    switch (event) {
      case 'open':
        _second = 0;
        _status = const PlayerStatus();
        playback.open('v${++_videos}');
        time.flushMicrotasks();
      case 'found':
        _report();
      case 'made':
        _report(smoothing: made, shown: 60);
      case 'late':
        _report(smoothing: made, shown: 40);
      case 'enough':
        _report(sourceFps: 60, enough: true);
      case 'sound':
        _report(height: 0);
      case 'lost':
        _again(lost: true);
      case 'jump':
        _second += 100;
        _again(lost: true);
      case 'pause':
        _again(paused: true);
      case 'end':
        _again(ended: true);
      case 'switch':
        playback.smooth = !playback.smooth;
      case 'wait':
        time.elapse(const Duration(minutes: 6));
      case 'fails':
        player.status!.addError(const PlayerException('not_smooth', ''));
      case 'ended':
        player.crash();
      default:
        throw ArgumentError(event);
    }
    time.flushMicrotasks();
  }
}
