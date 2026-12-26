import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../l10n/generated/app_localizations.dart';
import '../model/act.dart';
import '../model/media.dart';
import '../model/mpv_line.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../model/video_info.dart';
import '../ports/player.dart';
import 'folders.dart';
import 'halves.dart';
import 'mpv_connection.dart';
import 'mpv_glance.dart';
import 'mpv_host.dart';
import 'new_frames.dart';
import 'shared_work.dart';

/// mpv with its picture in our window, spoken to over its JSON IPC.
class MpvPlayer implements Player {
  final MpvHost _host;
  final Folders _folders;

  /// Hears what mpv logs, a line at a time, without what may name the film.
  final void Function(String line)? _said;
  MpvPlayer(this._host, this._folders, {this._said});

  @override
  final acts = Act.values.toSet();
  @override
  final settings = Setting.values.toSet();
  @override
  final halves = RightHalf.values;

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

  static int _starts = 0;
  MpvConnection? _connection;
  MpvGlance? _glance;
  final _position = ValueNotifier(Duration.zero);
  late StreamController<PlayerStatus> _reports;
  bool _quitting = false;

  /// The files through which overlays go, without their numbers.
  late String _overlays;

  late NewFrames _frames;
  late SharedWork _work;

  RightHalf? _right;
  late L10n _texts;

  /// The space of the picture, and whether new frames are made in it.
  Map<String, Object?> _space = const {};
  bool _works = false;
  ({String drawing, int width, int height})? _drawn;

  @override
  Future<Stream<PlayerStatus>> start(int picture, String language) async {
    _quitting = _works = false;
    _right = _drawn = null;
    final locale = Locale(language);
    _texts = lookupL10n(L10n.delegate.isSupported(locale) ? locale : const Locale('en'));
    final name = 'rife-kit-$pid-${_starts++}';
    final address = _host.address(name);
    await Directory(_folders.cache).create(recursive: true);
    _overlays = p.join(_folders.cache, name);
    _frames = _host.newFrames(p.join(_folders.cache, name));
    _work = SharedWork(_folders.cache, name);
    final mpv = await _host.start({
      for (final kept in ['gpu-shader-cache-dir', 'icc-cache-dir', 'watch-later-dir'])
        kept: p.join(_folders.cache, 'mpv'),
      'input-ipc-server': address,
      'idle': 'yes',
      'screenshot-dir': _folders.pictures,
      'msg-level': 'all=warn',
    }, picture);
    var running = true;
    final ended = mpv.ended.then((why) {
      running = false;
      if (!Platform.isWindows && File(address).existsSync()) File(address).deleteSync();
      _frames.dispose();
      _work.dispose();
      for (final layer in _laid) {
        File('$_overlays.$layer').deleteSync();
      }
      _laid.clear();
      return PlayerException('ended', why);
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
    var untrusted = false;
    void tell() => status.add(_status(values, frames, shown, _host.screen));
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
        if (event case {
          'event': 'log-message',
          'prefix': final String prefix,
          'level': final String level,
          'text': final String text,
        }) {
          if (mpvLine(prefix, level, text) case final line?) _said?.call(line);
          if (level != 'error' && level != 'fatal') continue;
        }
        switch (event) {
          case {'event': 'property-change', 'name': final String name}:
            values[name] = event['data'];
            if (name == 'osd-dimensions') {
              _space = event['data'] as Map<String, Object?>? ?? const {};
              unawaited(_draw());
            }
            if (name == 'speed') unawaited(_frames.speed(connection, (event['data'] as num? ?? 1).toDouble()));
            tell();
          case {'event': 'seek' || 'start-file'}:
            if (event['event'] == 'start-file') untrusted = false;
            _frames.jumping(true);
          case {'event': 'playback-restart'}:
            _frames.jumping(false);
            unawaited(look());
          case {'event': 'end-file', 'reason': 'error'}:
            status.addError(
              PlayerException(untrusted ? 'untrusted' : 'unplayable', event['file_error'] as String? ?? ''),
            );
          // Mbed TLS, which FFmpeg has on a phone
          case {'event': 'log-message', 'text': final String text} when text.contains('certificate verification'):
            untrusted = true;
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
      if (_connection != connection) return;
      tell();
      _work.tell(_status(values, frames, shown, _host.screen).busy);
    });
    return status.stream;
  }

  static PlayerStatus _status(Map<String, Object?> values, Said frames, double? shown, Screen? screen) {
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
      screen:
          screen ??
          Screen(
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

  @override
  Future<double> othersBusy() => _work.others();

  Future<void> _command(List<Object?> command) async => _connection?.command(command);

  @override
  ValueListenable<Duration> get position => _position;

  @override
  Future<void> open(String address, {Duration? start, bool loop = false}) async {
    _position.value = start ?? Duration.zero;
    final title = await _host.titleOf(address);
    await _command([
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
        if (title != null) 'force-media-title=%${utf8.encode(title).length}%$title',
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
  Future<Uint8List?> picture() async {
    final file = File('$_overlays.jpg');
    if (await _connection?.command(['screenshot-to-file', file.path, 'subtitles']) != true) return null;
    final bytes = await file.readAsBytes();
    await file.delete();
    return bytes;
  }

  @override
  Future<Uint8List?> glance(Duration at) async {
    final path = await _connection?.property('path');
    final program = _host.secondProgram;
    // A link would be opened a second time
    if (program == null || path is! String || path.contains('://')) return null;
    final glance = _glance ??= MpvGlance(program, _folders);
    return glance.at(path, at);
  }

  @override
  Future<void> smooth(Screen screen, {required String model, int? fps}) async {
    final connection = _connection;
    if (connection == null) return;
    if (await _frames.start(connection, screen, model: model, fps: fps)) return;
    if (_connection == null) return;
    _reports.addError(PlayerException('not_smooth', 'This mpv is built without the filter ${_frames.logs}.'));
  }

  @override
  Future<void> unsmooth() async {
    if (_connection case final connection?) await _frames.stop(connection);
  }

  @override
  Future<void> limit(String? level, {double gap = 0}) async {
    if (_connection case final connection?) await _frames.limit(connection, level, gap: gap);
  }

  @override
  Future<void> compare(RightHalf? right) async {
    _right = right;
    if (_connection case final connection?) await _frames.compare(connection, right);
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
