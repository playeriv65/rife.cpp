import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../l10n/generated/app_localizations.dart';
import '../model/media.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../model/video_info.dart';
import '../ports/player.dart';
import 'folders.dart';
import 'halves.dart';
import 'mpv_connection.dart';
import 'mpv_glance.dart';
import 'new_frames.dart';

/// mpv as a process that shows its picture in our window, spoken to over its JSON IPC.
class MpvPlayer implements Player {
  final String program;
  final Folders _folders;

  /// Whether this mpv is ours, which has the filter for new frames in it. That of the system needs VapourSynth.
  final bool _own;

  /// The mpv in the folder `player` beside this program, or on Linux without one that of the system; `RIFE_MPV` names another
  /// program instead. The settings are always ours.
  factory MpvPlayer(Folders folders) {
    final mpv = folders.tool('mpv', 'player');
    final own = Platform.isWindows || File(mpv).existsSync();
    return MpvPlayer._(Platform.environment['RIFE_MPV'] ?? (own ? mpv : 'mpv'), folders, own);
  }
  MpvPlayer._(this.program, this._folders, this._own);

  /// Properties whose changes mpv tells, and those that change all the time and are asked for once a second.
  static final _rare = [
    ...Media.properties,
    'path',
    'media-title',
    'pause',
    'eof-reached',
    'fullscreen',
    'duration',
    'width',
    'height',
    'container-fps',
    'current-tracks/video/image',
    'display-fps',
    'display-width',
    'display-height',
    'osd-dimensions',
    'video-out-params',
  ];
  static const _frequent = ['time-pos', 'estimated-vf-fps', 'frame-drop-count', 'demuxer-cache-time'];

  static const _halfLabel = 'half';
  static int _starts = 0;
  MpvConnection? _connection;
  MpvGlance? _glance;
  final _position = ValueNotifier(Duration.zero);
  late StreamController<PlayerStatus> _reports;
  bool _quitting = false;

  /// The files through which overlays go, without their numbers.
  late String _overlays;

  late NewFrames _frames;

  RightHalf? _right;
  late L10n _texts;

  /// The space of the picture, and whether new frames are made in it.
  Map<String, Object?> _space = const {};
  bool _works = false;

  /// The size of the frames that reach the screen.
  (int, int)? _size;
  String? _half;
  ({String drawing, int width, int height})? _drawn;

  @override
  Future<Stream<PlayerStatus>> start(int picture, String language) async {
    _quitting = _works = false;
    _right = _drawn = _half = _size = null;
    final locale = Locale(language);
    _texts = lookupL10n(L10n.delegate.isSupported(locale) ? locale : const Locale('en'));
    final name = 'rife-kit-$pid-${_starts++}';
    final address = Platform.isWindows ? '\\\\.\\pipe\\$name' : p.join(Directory.systemTemp.path, name);
    await Directory(_folders.cache).create(recursive: true);
    _overlays = p.join(_folders.cache, name);
    _frames = _own
        ? RifeFilter(
            library: p.join(_folders.program, 'player', Platform.isWindows ? 'rife.dll' : 'librife.so'),
            cache: _folders.cache,
          )
        : VapourSynthFilter(p.join(_folders.cache, name));
    final Process process;
    try {
      process = await Process.start(program, [
        '--config-dir=${p.join(_folders.program, 'player', 'settings')}',
        for (final kept in ['gpu-shader-cache-dir', 'icc-cache-dir', 'watch-later-dir'])
          '--$kept=${p.join(_folders.cache, 'mpv')}',
        '--input-ipc-server=$address',
        '--wid=$picture',
        '--idle=yes',
        // With a window from the start mpv ends when ours is gone, also after a crash of this program
        '--force-window=immediate',
        '--screenshot-dir=${_folders.pictures}',
        '--msg-level=all=warn',
      ], environment: _folders.environment);
    } on ProcessException catch (e) {
      throw PlayerException('program_missing', '$program: ${e.message}');
    }
    final said = <String>[]; // the last lines, to explain a crash
    for (final output in [process.stdout, process.stderr]) {
      output.transform(systemEncoding.decoder).listen((text) {
        said.addAll(text.trim().split('\n'));
        if (said.length > 20) said.removeRange(0, said.length - 20);
      });
    }
    var running = true;
    final ended = process.exitCode.then((code) {
      running = false;
      if (!Platform.isWindows && File(address).existsSync()) File(address).deleteSync();
      _frames.dispose();
      for (final layer in _laid) {
        File('$_overlays.$layer').deleteSync();
      }
      _laid.clear();
      return PlayerException('ended', 'exit status $code\n${said.join('\n')}');
    });
    final MpvConnection connection;
    try {
      connection = await MpvConnection.open(address, _rare, running: () => running);
    } on IOException {
      throw await ended;
    }
    _connection = connection;

    final status = _reports = StreamController<PlayerStatus>();
    final values = <String, Object?>{};
    Said frames = (smoothing: null, enough: false, error: null, fps: null);
    _Second? last;
    double? shown;
    final complaint = StringBuffer(); // of the filter that makes the new frames
    void tell() => status.add(_status(values, frames, shown));
    Future<void> look() async {
      final at = await connection.property('time-pos');
      if (at is num) _position.value = seconds(at);
    }

    void fail([String? why]) {
      status.addError(PlayerException('not_smooth', why ?? complaint.toString().trim()));
      complaint.clear();
    }

    Future<void> follow() async {
      await for (final event in connection.events) {
        switch (event) {
          case {'event': 'property-change', 'name': final String name}:
            values[name] = event['data'];
            if (name == 'osd-dimensions') {
              _space = event['data'] as Map<String, Object?>? ?? const {};
              unawaited(_draw());
            }
            if (name == 'video-out-params') {
              _size = switch (event['data']) {
                {'w': final int w, 'h': final int h} => (w, h),
                _ => null,
              };
              unawaited(_draw());
            }
            if (name == 'speed') unawaited(_frames.speed(connection, (event['data'] as num? ?? 1).toDouble()));
            tell();
          case {'event': 'seek' || 'start-file'}:
            _frames.jumping(true);
          case {'event': 'playback-restart'}:
            _frames.jumping(false);
            unawaited(look());
          case {'event': 'end-file', 'reason': 'error'}:
            status.addError(PlayerException('unplayable', event['file_error'] as String? ?? ''));
          case {'event': 'log-message', 'prefix': final String prefix, 'text': final String text}
              when prefix == _frames.logs:
            complaint.write(text);
          // The filter could not start, or stopped
          case {'event': 'log-message', 'prefix': 'user_filter_wrapper' || 'vf'}:
            fail();
        }
      }
      _connection = null;
      unawaited(_glance?.close());
      _glance = null;
      final why = await ended;
      await connection.close();
      if (!_quitting) status.addError(why);
      await status.close();
    }

    unawaited(follow());
    Timer.periodic(const Duration(milliseconds: 250), (clock) async {
      if (_connection != connection) return clock.cancel();
      if (values['path'] == null) return;
      await look();
      if (clock.tick % 4 != 0) return;
      for (final name in _frequent) {
        values[name] = await connection.property(name);
      }
      final before = frames.error;
      frames = await _frames.read(connection);
      _works = frames.smoothing != null;
      unawaited(_draw());
      if (frames.error case final error? when before == null) fail(error);
      values['estimated-vf-fps'] = frames.fps ?? values['estimated-vf-fps'];
      final second = _Second(values);
      shown = last?.framesUntil(second);
      last = second;
      if (_connection == connection) tell();
    });
    return status.stream;
  }

  static PlayerStatus _status(Map<String, Object?> values, Said frames, double? shown) {
    num number(String name) => values[name] as num? ?? 0;
    // On X11 an mpv in the window of another program does not know the size of the screen
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    final moves = values['current-tracks/video/image'] != true; // not the cover of a song
    return PlayerStatus(
      address: values['path'] as String?,
      title: values['media-title'] as String? ?? '',
      paused: values['pause'] == true,
      ended: values['eof-reached'] == true,
      fullScreen: values['fullscreen'] == true,
      position: seconds(number('time-pos')),
      duration: seconds(number('duration')),
      width: moves ? number('width').toInt() : 0,
      height: moves ? number('height').toInt() : 0,
      sourceFps: number('container-fps').toDouble(),
      fps: number('estimated-vf-fps') * (values['speed'] as num? ?? 1).toDouble(),
      screen: Screen(
        width: (values['display-width'] as num? ?? display?.size.width ?? 0).toInt(),
        height: (values['display-height'] as num? ?? display?.size.height ?? 0).toInt(),
        rate: number('display-fps').toDouble(),
      ),
      smoothing: frames.smoothing,
      enough: frames.enough,
      shown: shown,
      media: Media.of(values),
    );
  }

  Future<void> _command(List<Object?> command) async => _connection?.command(command);

  @override
  ValueListenable<Duration> get position => _position;

  @override
  Future<void> open(String address, {Duration? start, bool loop = false}) {
    _position.value = start ?? Duration.zero;
    return _command([
      'loadfile',
      address,
      'replace',
      -1,
      [
        'pause=no',
        if (start != null) 'start=${start.asSeconds}',
        // The answer to `resume-playback` is asked before `start` is looked at
        if (start != null) 'resume-playback=no',
        'loop-file=${loop ? 'inf' : 'no'}',
      ].join(','),
    ]);
  }

  @override
  Future<Object?> command(List<Object?> command) async => _connection?.ask(command);

  @override
  Future<void> key(String name) => _command(['keypress', name]);

  final Set<int> _laid = {};

  @override
  Future<void> lay(int layer, Drawing? drawing) async {
    if (_connection == null) return;
    if (drawing == null) return _command(['overlay-remove', layer]);
    final file = '$_overlays.$layer';
    _laid.add(layer);
    // mpv copies it before it answers
    await File(file).writeAsBytes(drawing.pixels);
    final (:at, :width, :height, pixels: _) = drawing;
    await _command(['overlay-add', layer, at.dx.round(), at.dy.round(), file, 0, 'bgra', width, height, width * 4]);
  }

  @override
  Future<Uint8List?> glance(Duration at) async {
    final path = await _connection?.property('path');
    if (path is! String || path.contains('://')) return null; // a link would be opened a second time
    final glance = _glance ??= MpvGlance(program, _folders);
    return glance.at(path, at);
  }

  @override
  Future<void> smooth(Screen screen, {required String model, int? fps}) async {
    final connection = _connection;
    if (connection == null) return;
    _half = null; // the filters are set anew
    if (await _frames.start(connection, screen, model: model, fps: fps)) return;
    if (_connection == null) return;
    _reports.addError(PlayerException('not_smooth', 'This mpv is built without the filter ${_frames.logs}.'));
  }

  @override
  Future<void> unsmooth() async {
    if (_connection case final connection?) await _frames.stop(connection);
  }

  @override
  Future<void> limit(Quality? best, {double gap = 0}) async {
    if (_connection case final connection?) await _frames.limit(connection, best, gap: gap);
  }

  @override
  Future<void> compare(RightHalf? right) async {
    _right = right;
    if (_connection case final connection?) await _frames.compare(connection, right == RightHalf.film ? right : null);
    await _draw();
  }

  /// The line and the names of the halves. While no new frames are made both halves are the same, and there are none.
  Future<void> _draw() async {
    final wanted = switch (_right) {
      final right? when _works => halvesDrawing(_space, _texts.smooth, switch (right) {
        RightHalf.film => _texts.filmAsItIs,
        RightHalf.dis => 'DIS',
        RightHalf.memc => _texts.memc,
      }),
      _ => null,
    };
    final half = switch ((_right, _size)) {
      (final right?, (final w, final h)) when _works && right.prepared => halfFrom(_folders.demoBy(right.name), w, h),
      _ => null,
    };
    if (half != _half) {
      _half = half;
      await _command(['vf', 'remove', '@$_halfLabel']);
      if (half != null) await _command(['vf', 'add', '@$_halfLabel:lavfi=graph=%${utf8.encode(half).length}%$half']);
    }
    if (wanted == _drawn) return;
    _drawn = wanted;
    final (:drawing, :width, :height) = wanted ?? (drawing: '', width: 0, height: 0);
    await _command(['osd-overlay', 1, wanted == null ? 'none' : 'ass-events', drawing, width, height]);
  }

  @override
  Future<void> quit() {
    _quitting = true;
    return _command(['quit']);
  }
}

/// Where the playback was at a moment, to count the frames that reached the screen since then.
class _Second {
  final _at = DateTime.now();
  final Object? _path;
  final double _position, _fps, _speed;
  final int _dropped;
  final bool _runs;
  _Second(Map<String, Object?> values)
    : _path = values['path'],
      _position = (values['time-pos'] as num? ?? 0).toDouble(),
      _fps = (values['estimated-vf-fps'] as num? ?? 0).toDouble(),
      _speed = (values['speed'] as num? ?? 1).toDouble(),
      _dropped = (values['frame-drop-count'] as num? ?? 0).toInt(),
      _runs = values['pause'] == false && values['eof-reached'] != true;

  /// In a second; null if the playback was paused or jumped.
  double? framesUntil(_Second next) {
    final seconds = next._at.difference(_at).inMicroseconds / 1e6, played = next._position - _position;
    if (!_runs || !next._runs || _path != next._path || _speed != next._speed) return null;
    if (played <= 0 || played > 1.5 * seconds * _speed || next._dropped < _dropped) return null;
    return math.max(0, (played * next._fps - (next._dropped - _dropped)) / seconds);
  }
}
