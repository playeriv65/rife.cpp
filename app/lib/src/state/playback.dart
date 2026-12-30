import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../model/level_limit.dart';
import '../model/media.dart';
import '../model/player_status.dart';
import '../model/shortfall.dart';
import '../model/smoothing.dart';
import '../ports/handheld.dart';
import '../ports/player.dart';
import '../ports/app_window.dart';
import 'controls.dart';
import 'log.dart';
import 'models.dart';
import 'preferences.dart';
import 'recent.dart';
import 'speed_test.dart';

/// The video that plays, and whether new frames are put into it. The player starts with the first video and starts again after
/// a crash.
class Playback extends ChangeNotifier {
  final Player player;
  final AppWindow window;

  /// The phone or tablet; null on a computer.
  final Handheld? handheld;
  final Preferences _preferences;
  final SpeedTest speedTest;
  final Models models;

  /// What is on its picture.
  late final Controls controls;

  /// What was played before.
  final Recent recent;

  /// The address of a short film that comes with the program; null where it is missing.
  final String? demo;

  /// Whether the speed test may run without being asked for. In a browser it would load a network that nobody has asked for yet.
  final bool _testsItself;

  /// Hears what happens, and which names it must not keep.
  final Log? _log;

  static const _name = 'RIFE Kit';

  Future<void>? _started;
  Future<void>? _ended;
  PlayerStatus _status = const PlayerStatus();
  String? _asked;

  /// The film that the player still has after it was asked for another one.
  String? _former;
  PlayerException? _error;
  PlayerException? _notSmooth;

  /// Runs while the video or the first new frames are awaited. A computer without a GPU needs three minutes for the first ones.
  Timer? _patience;
  static const _longest = Duration(minutes: 5);
  LevelLimit _limit = LevelLimit(1);

  /// Why new frames are missing, while that is said: some seconds, once per video and reason.
  Shortfall? get shortfall => _shortfall;
  Shortfall? _shortfall;
  final _watch = ShortfallWatch();
  Timer? _saying;
  static const _said = Duration(seconds: 12);

  int _played = 0;

  /// Seconds for which the plugin has not said how it does. A jump ends it and starts another one, which is no news.
  int _silent = 0;
  static const _longestSilence = 5;
  late final Timer _idle;

  /// What the player was last told: how to make new frames, and how good.
  (Screen, String, int?)? _told;

  /// The network of the new frames, with its date: an update has the same file.
  String? _network;
  (String?, double)? _toldLimit;

  /// Width and height of the last film, as [handheld] was told.
  (int, int)? _seen;

  Drag _drag = Drag.none;
  late final StreamSubscription<Drag> _drags;
  late final List<StreamSubscription<void>> _outside;

  Playback(
    this.player,
    this.window,
    this._preferences,
    this.speedTest,
    this.models, {
    this.demo,
    this.handheld,
    this._testsItself = true,
    this._log,
  }) : recent = Recent(_preferences) {
    controls = Controls(this);
    if (_log case final log?) addListener(PlaybackLog(this, log).look);
    speedTest.addListener(_changed);
    models.addListener(_changed);
    _drags = window.drags.listen((drag) {
      _drag = drag;
      _changed();
    });
    _outside = [
      // mpv says whether the film has the whole screen, so that buttons and keys agree with it
      window.fullScreens.listen((on) {
        if (on != _status.fullScreen) player.command(['set_property', 'fullscreen', on]);
      }),
      _preferences.outside.listen((_) {
        if (_limit.climbing) _limit = _newLimit();
        _changed();
      }),
      ?handheld?.interruptions.listen((_) => pause()),
      ?handheld?.enlarged.listen((_) {
        small = false;
        if (_hidden) hide(); // its small window was closed
      }),
      ?handheld?.shrunk.listen((_) {
        if (_status.address == null || _small) return; // a video of a page, or asked for here
        _small = true;
        controls.sleep();
        notifyListeners();
      }),
    ];
    _preferences.addListener(_tellSmall);
    _tellSmall();
    // A video that the program was started with comes first
    _idle = Timer(Duration.zero, _test);
  }

  static const smallKey = 'small_at_home';
  static bool shrinks(Preferences preferences) => preferences[smallKey] != false;
  bool? _shrinks;
  void _tellSmall() {
    final now = shrinks(_preferences);
    if (now != _shrinks) handheld?.smallAtHome(_shrinks = now);
  }

  void _test() => _testsItself ? speedTest.run() : speedTest.end();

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
  bool get smooth => !_compares && _preferences['smooth'] != false;
  set smooth(bool on) {
    _preferences['smooth'] = on;
    _notSmooth = null;
    _changed();
  }

  /// Whether the video is a comparison ([DemoComparison]): it has its new frames already, and plays again and again.
  bool get compares => _compares && _status.address != null;
  bool _compares = false;

  /// Whether the window is a small one above all others.
  bool get small => _small;
  bool _small = false;
  set small(bool on) {
    if (on == _small) return;
    _small = on;
    // On a phone the system makes it small as it is
    if (on && _status.fullScreen && handheld == null) player.command(['set_property', 'fullscreen', false]);
    window.setSmall(on ? (_status.width > 0 ? _status.width / _status.height : 16 / 9) : null);
    if (!on && _onTop) window.setOnTop(true);
    notifyListeners();
  }

  /// Whether the window stays above all others in the size that it has, until the film is closed.
  bool get onTop => _onTop;
  bool _onTop = false;
  set onTop(bool on) {
    if (on == _onTop) return;
    window.setOnTop(_onTop = on);
    notifyListeners();
  }

  /// Whether a film has the window to itself.
  bool get alone => _status.address != null && _error == null;

  /// Whether what plays is a file of this computer and not a link.
  bool get isFile => _status.address?.contains('://') == false;

  /// Whether the volume may go beyond 100%.
  set boost(bool on) => _preferences['boost'] = on;

  /// What the user chose: a [Preset], or a level by name, [byHand].
  Preset? get preset => byHand == null ? Preset.of(_preferences['level']) ?? Preset.balanced : null;
  set preset(Preset? preset) => _choose(preset!.name);

  /// Such a level stays, however slow it is; null: one of the presets.
  String? get byHand => switch (_preferences['level']) {
    final String level when level.contains('/') => level,
    _ => null,
  };
  set byHand(String? level) => _choose(level!);

  void _choose(String level) {
    _preferences['level'] = level;
    if (_limit.climbing) _limit = _newLimit();
    _changed();
  }

  /// Frames per second with new frames: 60, or 120 if the user chose that and the screen shows it evenly.
  int get fps => _preferences['fps'] == 120 && _status.suits(120) ? 120 : 60;
  set fps(int fps) {
    _preferences['fps'] = fps;
    _changed();
  }

  /// The size of a frame as it is made: no larger than the screen.
  int get _lines => _status.screen.linesOf(_status.width, _status.height);

  /// What the network has for this size; null before it is known.
  SizeLevels? get levels => _status.width == 0 ? null : models.current?.levelsFor(_lines);

  /// What the speed test found for this size.
  SizeSpeeds? get speeds => _status.width == 0 ? null : speedTest.speedsFor(_lines);

  /// The level of a preset for this film, if the computer keeps up; null before the network is known.
  String? levelOf(Preset preset) => speeds?.of(preset, fps: fps) ?? levels?.presets[preset];

  /// Whether the GPU is fast enough for a level; null where the speed test did not need to know.
  bool? keepsUp(String level) {
    final (all, speeds) = (levels?.all, this.speeds);
    if (all == null || speeds == null) return null;
    final at = all.indexOf(level);
    for (final MapEntry(key: other, value: speed) in speeds.levels.entries) {
      final fits = SpeedTest.keepsUp(speed, fps: fps);
      // A better level takes longer
      if (other == level || (fits ? at < all.indexOf(other) : at > all.indexOf(other))) return fits;
    }
    return null;
  }

  /// The level that is in use instead of that of the preset, because the computer did not keep up.
  String? get lowered {
    if (_limit.climbing) return null; // nobody knows yet what it can do
    final (used, wanted) = (_status.smoothing?.level, preset == null ? null : levelOf(preset!));
    if (used == null || wanted == null) return null;
    final all = levels?.all ?? const [];
    return all.contains(used) && all.indexOf(used) < all.indexOf(wanted) ? used : null;
  }

  /// The best level that may be used for the preset. Before the speed test that is a fast one, and then better ones as long as all frames reach the screen.
  /// The one in use can be faster: the filter takes it back by its own times, and [LevelLimit] by the frames that reach the screen.
  String get _level {
    if (byHand case final level?) return level;
    final automatic = levels?.automatic;
    if (automatic == null) return preset!.name;
    return 'max-${automatic[math.min(automatic.indexOf(levelOf(preset!)!), _limit.best)]}';
  }

  /// Whether the preset for speed helps against [shortfall]: it is a faster level than the one that was chosen by hand.
  bool get smoothHelps {
    final (all, level, fastest) = (levels?.all ?? const <String>[], byHand, levelOf(Preset.smooth));
    return _shortfall != Shortfall.late &&
        level != null &&
        fastest != null &&
        all.indexOf(fastest) < all.indexOf(level);
  }

  /// A second in which [PlayerStatus.missed] is known. The presets take a faster level by themselves first.
  Future<void> _lookForShortfall() async {
    final PlayerStatus(:address, :missed, :busy, :smoothing) = _status;
    final fastest = (levels?.automatic.indexOf(smoothing!.level) ?? 0) <= 0;
    if (!_watch.second(byHand != null || fastest ? missed : 0)) return;
    final others = await player.othersBusy();
    if (address != _status.address) return;
    final why = Shortfall.of(missed: missed, busy: busy, others: others);
    if (why == null || !_watch.says(why)) return;
    debugPrint(
      'New frames are missing (${why.name}): ${(100 * missed).round()}% of ${_status.fps.round()} fps, ${smoothing!.level}, '
      '${smoothing.meanMs.toStringAsFixed(1)} ms per new frame, ${smoothing.leftOut} left out in ${Smoothing.seconds} s, '
      '${(100 * _status.late).round()}% late, GPU ${(100 * busy).round()}%, other videos ${(100 * others).round()}%',
    );
    _say(why);
  }

  void _say(Shortfall? why) {
    _saying?.cancel();
    _saying = why == null ? null : Timer(_said, () => _say(null));
    if (why == _shortfall) return;
    _shortfall = why;
    notifyListeners();
  }

  LevelLimit _newLimit() {
    final count = levels?.automatic.length ?? 1;
    return speeds == null ? LevelLimit.climbing(count) : LevelLimit(count);
  }

  Motion get motion {
    if (_asked == null || _error != null) return Motion.nothing;
    if (_status.width == 0) return _status.position > Duration.zero ? Motion.noPicture : Motion.opening;
    if (speedTest.wrong != null || _notSmooth != null) return Motion.failed;
    if (!smooth) return Motion.off;
    if (_status.enough) return Motion.enough;
    if (_status.smoothing == null) return _status.ended ? Motion.off : Motion.preparing;
    return _status.settled && _status.seen < 0.95 * _status.fps ? Motion.slow : Motion.smooth;
  }

  /// The code of the error behind [Motion.failed].
  String get failedCode => (speedTest.wrong?.code ?? _notSmooth?.code)!;

  static const _subtitles = ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.sup', '.idx'];

  /// Plays a file or a link, on from where it was left; subtitles are added to the video that plays. [grows]: see [Player.open].
  Future<void> open(String address, {Duration? start, bool compares = false, Duration? grows}) async {
    _log?.cleaner.hide(address);
    if (_status.address != null && _subtitles.any(address.toLowerCase().endsWith)) return addSubtitles(address);
    await _remember();
    _error = null;
    _asked = address;
    _former = _status.address == address ? null : _status.address;
    _compares = compares;
    _endTest();
    try {
      await (_started ??= _start());
      await player.open(address, start: start, loop: address == demo || (compares && grows == null), grows: grows);
      // A phone has no room for anything beside a film
      if (handheld != null) await player.command(['set_property', 'fullscreen', true]);
    } on PlayerException catch (e) {
      _started = null;
      _error = e;
      notifyListeners();
    }
  }

  Future<void> addSubtitles(String file) {
    _log?.cleaner.hide(file);
    return player.command(['sub-add', file, 'select']);
  }

  Future<void> addSound(String file) {
    _log?.cleaner.hide(file);
    return player.command(['audio-add', file, 'select']);
  }

  /// Plays the video on that the player crashed with.
  Future<void> resume() => open(_status.address!, start: _status.position, compares: _compares);

  /// Shows what new frames do.
  Future<void> openDemo() => open(demo!, start: Duration.zero);

  /// Plays the file [by] places further in the list; nothing at its ends.
  Future<void> step(int by) async {
    final entries = _status.media.entries;
    final next = entries.indexWhere((entry) => entry.current) + by;
    if (next >= 0 && next < entries.length) await playEntry(next);
  }

  Future<void> playEntry(int index) async {
    await _remember();
    await player.command(['playlist-play-index', index]);
    await player.command(['set_property', 'pause', false]);
  }

  void forget(String address) {
    recent.remove(address);
    notifyListeners();
  }

  /// Closes the video and goes back to the first page.
  Future<void> close() async {
    await _remember();
    small = onTop = false;
    _asked = null;
    await player.command(['set_property', 'fullscreen', false]);
    await player.command(['stop']);
  }

  /// Lets mpv note where the video is, and which sound and subtitles it has, unless it has just begun or is over.
  Future<void> _remember() async {
    final PlayerStatus(:address, :title, :duration, :ended, media: Media(:volume)) = _status;
    if (address != null && volume != _preferences['volume']) _preferences['volume'] = volume;
    if (address == null || address == demo || _compares || _error != null || duration <= Duration.zero) return;
    final at = player.position.value;
    final left = duration - at;
    final within =
        !ended && at > const Duration(seconds: 10) && left > const Duration(seconds: 10) && left > duration * 0.03;
    // A file that was given to a page is gone with the page
    if (!address.startsWith('blob:')) {
      recent.add(address, title: title, position: within ? at : Duration.zero, duration: duration);
    }
    await player.command([within ? 'write-watch-later-config' : 'delete-watch-later-config']);
  }

  /// For the time in which something else takes the place of the picture.
  Future<void> pause() async {
    if (_status.playing) await player.command(['set_property', 'pause', true]);
  }

  /// For something else that needs the whole GPU.
  void makeRoom() {
    _endTest();
    pause();
  }

  /// Whether another app has the place of this one.
  bool _hidden = false;

  /// Another app has taken the place of this one. A window on a computer plays on when it is covered, a phone does not: the network goes, as only one app
  /// at a time can have the DSP.
  Future<void> hide() async {
    _hidden = true;
    if (handheld == null || _small) return;
    speedTest.rest();
    _changed();
    await pause();
  }

  /// This one is back.
  void show() {
    _hidden = false;
    _changed();
    controls.wake(); // the film is paused on a phone, and a still picture alone looks as if it hung
    speedTest.goOn();
  }

  Future<void> quit() async {
    _endTest();
    await _remember();
    await player.quit();
    await _ended;
  }

  Future<void> _start() async {
    final picture = await window.createPicture();
    if (picture == null) throw const PlayerException('no_window', '');
    final ended = Completer<void>();
    _ended = ended.future;
    (await player.start(picture, _preferences.language)).listen(
      (status) {
        if (status.fullScreen != _status.fullScreen) window.setFullScreen(status.fullScreen);
        if (status.title != _status.title) window.setTitle(status.title.isEmpty ? _name : '${status.title} – $_name');
        final another = status.address != _status.address;
        if (status.playing != _status.playing) handheld?.playing(status.playing);
        final seen = status.turned ? (status.height, status.width) : (status.width, status.height);
        if (status.width > 0 && seen != _seen) handheld?.filmIs(seen.$1, seen.$2);
        if (status.width > 0) _seen = seen;
        final resized = status.width > 0 && (status.width != _status.width || status.height != _status.height);
        if (another) {
          _watch.begin();
          _say(null);
          _notSmooth = null;
          times.clear();
        }
        final second = status.position != _status.position;
        final before = status.address == _status.address ? _status.smoothing : null;
        _silent = status.smoothing != null ? 0 : _silent + (second ? 1 : 0);
        _status = switch (status.smoothing) {
          _ when !smooth => status.withSmoothing(null),
          null when _silent <= _longestSilence => status.withSmoothing(before),
          _ => status,
        };
        if (status.address != _former) _former = null;
        if (another || resized) _limit = _newLimit(); // the size decides what the presets are
        if (second) _second();
        _changed();
      },
      onError: (Object error) {
        switch (error as PlayerException) {
          case PlayerException(code: 'not_smooth' || 'no_webgpu' || 'not_readable'):
            _notSmooth = error;
            _changed();
          default:
            _error = error;
        }
        notifyListeners();
      },
      onDone: () {
        _started = _told = _toldLimit = null;
        _patience?.cancel();
        handheld?.playing(false);
        if (_status.fullScreen) window.setFullScreen(false);
        small = onTop = false;
        ended.complete();
      },
    );
    if (_preferences['boost'] == true) await player.command(['set_property', 'volume-max', 150]);
    if (_preferences['volume'] case final num volume) await player.command(['set_property', 'volume', volume]);
  }

  /// A second of the video was played.
  void _second() {
    final PlayerStatus(:smoothing, :shown, :late, :settled) = _status;
    if (++_played % 30 == 0) _remember(); // a crash or the end of the system asks for nothing
    if (smoothing == null) return;
    times.add(smoothing.meanMs);
    if (times.length > 60) times.removeAt(0);
    if (levels == null) models.again(); // a browser has read the network now
    if (shown == null || !settled || _drag != Drag.none || byHand != null) {
      _limit.disturbed();
    } else {
      _limit.second(late, levels?.automatic.indexOf(smoothing.level) ?? 0);
    }
    shown == null || !settled || _drag != Drag.none ? _watch.disturbed() : unawaited(_lookForShortfall());
  }

  void _changed() {
    _followModel();
    if (models.loaded && models.current == null && smooth) _notSmooth = const PlayerException('no_model', '');
    if (_started != null && _error == null) _tell();
    final waits = switch (motion) {
      Motion.opening => true,
      Motion.preparing => _status.playing,
      _ => false,
    };
    if (waits) {
      _patience ??= Timer(_longest, _giveUp);
    } else {
      _patience?.cancel();
      _patience = null;
    }
    notifyListeners();
  }

  /// Another network begins anew.
  void _followModel() {
    final model = models.current;
    final network = model == null ? null : '${model.id} ${model.date}';
    if (network == _network) return;
    final first = _network == null;
    _network = network;
    if (first) return;
    // The player takes a filter with the same settings for the one that it has
    if (_told != null) player.unsmooth();
    _told = _notSmooth = null;
    _limit = _newLimit();
    if (_asked == null && !_idle.isActive) _test();
  }

  void _giveUp() {
    _patience = null;
    if (motion == Motion.opening) {
      _error = const PlayerException('unplayable', '');
      player.quit(); // it would go on trying
    } else {
      _notSmooth = const PlayerException('not_ready', '');
    }
    _changed();
  }

  void _tell() {
    final level = _level;
    // The window follows the mouse as fast as the GPU draws it, for which new frames make room
    final limit = switch (_drag) {
      Drag.none => (level, 0.0),
      Drag.move => (level, 0.4),
      Drag.size => (null, 0.0),
    };
    if (limit != _toldLimit && _status.width > 0) {
      _changes();
      _toldLimit = limit;
      player.limit(limit.$1, gap: limit.$2);
    }
    final model = models.current?.file;
    // The size of the video decides about the level, so it is known first. A filter that fails while a video is opened ends it
    final known = _status.width > 0 && _former == null;
    final seen = handheld == null || !_hidden || _small;
    final wants = seen && model != null && smooth && speedTest.wrong == null && _notSmooth == null && known;
    final rate = byHand == null && _limit.exhausted && _status.suits(48) ? 48 : fps;
    final wanted = wants ? (_status.screen, model, rate == 60 ? null : rate) : null;
    if (wanted == _told) return;
    _changes();
    _told = wanted;
    wanted == null ? player.unsmooth() : player.smooth(wanted.$1, model: wanted.$2, fps: wanted.$3);
  }

  /// What was said of the frames is over.
  void _changes() {
    _watch.disturbed();
    _say(null);
  }

  /// The speed test and a video would slow each other down.
  void _endTest() {
    _idle.cancel();
    speedTest.end();
  }

  @override
  void dispose() {
    _idle.cancel();
    _patience?.cancel();
    _saying?.cancel();
    _drags.cancel();
    for (final one in _outside) {
      one.cancel();
    }
    _preferences.removeListener(_tellSmall);
    speedTest.removeListener(_changed);
    models.removeListener(_changed);
    controls.dispose();
    super.dispose();
  }
}
