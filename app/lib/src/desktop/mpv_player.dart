import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../model/action.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../model/video_info.dart';
import '../ports/player.dart';
import 'folders.dart';
import 'mpv_connection.dart';
import 'mpv_input.dart';

/// mpv as a process that shows its picture in our window, spoken to over its JSON IPC.
class MpvPlayer implements Player {
  final String program;
  final Folders _folders;

  /// The mpv that `RIFE_MPV` names, else the one in the folder `player` beside this program, else on Linux that of the
  /// system. The settings are always ours.
  factory MpvPlayer(Folders folders) {
    final own = folders.tool('mpv', 'player');
    return MpvPlayer._(
      Platform.environment['RIFE_MPV'] ?? (Platform.isWindows || File(own).existsSync() ? own : 'mpv'),
      folders,
    );
  }
  MpvPlayer._(this.program, this._folders);

  /// Properties whose changes mpv tells, and those that change all the time and are asked for once a second.
  static const _rare = [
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
    'speed',
  ];
  static const _frequent = ['time-pos', 'estimated-vf-fps', 'frame-drop-count'];

  /// Of the VapourSynth in the folder `player`; without it mpv looks for an installed one.
  String get _vapourSynth =>
      p.join(_folders.program, 'player', 'python', 'Lib', 'site-packages', 'vapoursynth', 'vsscript.dll');

  static int _starts = 0;
  MpvConnection? _connection;
  MpvInput? _input;
  late StreamController<PlayerStatus> _reports;
  bool _quitting = false;

  /// The plugin writes into the first how it does, and reads from the second how good its frames may be.
  late File _smoothing, _limit;

  @override
  Future<Stream<PlayerStatus>> start(int picture, String language) async {
    _quitting = false;
    final name = 'rife-player-$pid-${_starts++}';
    final address = Platform.isWindows ? '\\\\.\\pipe\\$name' : p.join(Directory.systemTemp.path, name);
    await Directory(_folders.cache).create(recursive: true);
    _smoothing = File(p.join(_folders.cache, '$name.json'));
    _limit = File(p.join(_folders.cache, '$name.limit'));
    final Process process;
    try {
      process = await Process.start(
        program,
        [
          '--config-dir=${p.join(_folders.program, 'player', 'settings')}',
          for (final kept in ['gpu-shader-cache-dir', 'icc-cache-dir', 'watch-later-dir'])
            '--$kept=${p.join(_folders.cache, 'mpv')}',
          '--input-ipc-server=$address',
          '--wid=$picture',
          '--idle=yes',
          // With a window from the start mpv ends when ours is gone, also after a crash of this program
          '--force-window=immediate',
          '--script-opts-append=modernz-language=$language',
          '--msg-level=all=warn',
        ],
        environment: {..._folders.environment, if (File(_vapourSynth).existsSync()) 'VSSCRIPT_PATH': _vapourSynth},
      );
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
      for (final file in [if (!Platform.isWindows) File(address), _smoothing, _limit]) {
        if (file.existsSync()) file.deleteSync();
      }
      return PlayerException('ended', 'exit status $code\n${said.join('\n')}');
    });
    final MpvConnection connection;
    try {
      connection = await MpvConnection.open(address, _rare, running: () => running);
    } on IOException {
      throw await ended;
    }
    _connection = connection;
    _input = MpvInput(connection);

    final status = _reports = StreamController<PlayerStatus>();
    final values = <String, Object?>{};
    Json? smoothing;
    _Second? last;
    double? shown;
    final complaint = StringBuffer(); // of the filter that makes the new frames
    void tell() => status.add(_status(values, smoothing, shown));
    Future<void> follow() async {
      await for (final event in connection.events) {
        switch (event) {
          case {'event': 'property-change', 'name': final String name}:
            values[name] = event['data'];
            tell();
          // On its way to an exact place mpv decodes from the last key frame before it. All these frames go through the filter and
          // nobody sees them, so none are added; and the first picture comes sooner without
          case {'event': 'seek' || 'start-file'}:
            _jumping = true;
            _writeLimit();
          case {'event': 'playback-restart'}:
            _jumping = false;
            _writeLimit();
          case {'event': 'end-file', 'reason': 'error'}:
            status.addError(PlayerException('unplayable', event['file_error'] as String? ?? ''));
          case {'event': 'log-message', 'prefix': 'vapoursynth', 'text': final String text}:
            complaint.write(text);
          // The filter could not start, or stopped
          case {'event': 'log-message', 'prefix': 'user_filter_wrapper' || 'vf'}:
            status.addError(PlayerException('not_smooth', complaint.toString().trim()));
            complaint.clear();
        }
      }
      _connection = _input = null;
      final why = await ended;
      await connection.close();
      if (!_quitting) status.addError(why);
      await status.close();
    }

    unawaited(follow());
    Timer.periodic(const Duration(seconds: 1), (clock) async {
      if (_connection != connection) return clock.cancel();
      if (values['path'] == null) return;
      for (final name in _frequent) {
        values[name] = await connection.property(name);
      }
      smoothing = await _readSmoothing();
      final second = _Second(values);
      shown = last?.framesUntil(second);
      last = second;
      if (_connection == connection) tell();
    });
    return status.stream;
  }

  Future<Json?> _readSmoothing() async {
    try {
      return jsonDecode(await _smoothing.readAsString()) as Json;
    } on FileSystemException {
      return null; // off, or the first new frame is still to come
    }
  }

  static PlayerStatus _status(Map<String, Object?> values, Json? smoothing, double? shown) {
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
      fps: number('estimated-vf-fps').toDouble(),
      screen: Screen(
        width: (values['display-width'] as num? ?? display?.size.width ?? 0).toInt(),
        height: (values['display-height'] as num? ?? display?.size.height ?? 0).toInt(),
        rate: number('display-fps').toDouble(),
      ),
      smoothing: smoothing == null ? null : Smoothing.fromJson(smoothing),
      enough: smoothing?['new_frames'] == false,
      shown: shown,
    );
  }

  Future<bool> _command(List<Object?> command) async => await _connection?.command(command) ?? false;

  @override
  Future<void> open(String address, {Duration start = Duration.zero}) =>
      _command(['loadfile', address, 'replace', -1, 'pause=no,start=${start.asSeconds}']);

  @override
  Future<void> smooth(Screen screen, {int? fps}) async {
    final taken = await _command([
      'set_property',
      'vf',
      [
        {
          'name': 'vapoursynth',
          'label': 'rife',
          'params': {
            'file': '~~/rife.vpy',
            // By default as many as the CPU has threads. A change of the filter throws them away, and [limit] has to wait for them
            'concurrent-frames': '6',
            'user-data': jsonEncode({
              'Status': _smoothing.path,
              'Limit': _limit.path,
              'Fps_Out': fps ?? 'auto',
              'Display': screen.rate,
              'Screen_W': screen.width,
              'Screen_H': screen.height,
            }),
          },
        },
      ],
    ]);
    if (!taken && _connection != null) {
      _reports.addError(const PlayerException('not_smooth', 'This mpv is built without VapourSynth.'));
    }
  }

  @override
  Future<void> unsmooth() async {
    await _command(['set_property', 'vf', <Object>[]]);
    // Of a video that needed no new frames, for which nothing runs that would do it
    if (_smoothing.existsSync()) _smoothing.deleteSync();
  }

  @override
  Future<void> limit(Quality? best, {double gap = 0}) async {
    _wantedLimit = '${best?.name ?? 'none'} $gap';
    _writeLimit();
  }

  String _wantedLimit = Quality.best.name;
  bool _jumping = false;

  void _writeLimit() => _limit.writeAsStringSync(_jumping ? 'none' : _wantedLimit);

  @override
  Future<void> say(String text) => _command(['show-text', text, 2000]);

  @override
  Future<void> pause() => _command(['set_property', 'pause', true]);

  @override
  Future<void> quit() {
    _quitting = true;
    return _command(['quit']);
  }

  @override
  void pointer(PointerEvent event, double pixelRatio) => _input?.pointer(event, pixelRatio);

  @override
  void key(KeyEvent event) => _input?.key(event);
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
