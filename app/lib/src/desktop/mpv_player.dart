import 'dart:async';
import 'dart:convert';
import 'dart:io';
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
    'display-fps',
  ];
  static const _frequent = ['time-pos', 'estimated-vf-fps'];

  /// Of the VapourSynth in the folder `player`; without it mpv looks for an installed one.
  String get _vapourSynth =>
      p.join(_folders.program, 'player', 'python', 'Lib', 'site-packages', 'vapoursynth', 'vsscript.dll');

  static int _starts = 0;
  MpvConnection? _connection;
  MpvInput? _input;
  late StreamController<PlayerStatus> _reports;
  bool _quitting = false;

  /// The plugin writes here how it does, as long as it works.
  late File _smoothing;

  @override
  Future<Stream<PlayerStatus>> start(int picture) async {
    _quitting = false;
    final name = 'rife-player-$pid-${_starts++}';
    final address = Platform.isWindows ? '\\\\.\\pipe\\$name' : p.join(Directory.systemTemp.path, name);
    await Directory(_folders.cache).create(recursive: true);
    _smoothing = File(p.join(_folders.cache, '$name.json'));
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
          '--script-opts-append=modernz-language=${PlatformDispatcher.instance.locale.languageCode}',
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
      for (final file in [if (!Platform.isWindows) File(address), _smoothing]) {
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
    Smoothing? smoothing;
    final complaint = StringBuffer(); // of the filter that makes the new frames
    void tell() => status.add(_status(values, smoothing));
    Future<void> follow() async {
      await for (final event in connection.events) {
        switch (event) {
          case {'event': 'property-change', 'name': final String name}:
            values[name] = event['data'];
            tell();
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
      if (_connection == connection) tell();
    });
    return status.stream;
  }

  Future<Smoothing?> _readSmoothing() async {
    try {
      return Smoothing.fromJson(jsonDecode(await _smoothing.readAsString()) as Json);
    } on FileSystemException {
      return null; // off, or the first new frame is still to come
    }
  }

  static PlayerStatus _status(Map<String, Object?> values, Smoothing? smoothing) {
    num number(String name) => values[name] as num? ?? 0;
    return PlayerStatus(
      address: values['path'] as String?,
      title: values['media-title'] as String? ?? '',
      paused: values['pause'] == true,
      ended: values['eof-reached'] == true,
      fullScreen: values['fullscreen'] == true,
      position: seconds(number('time-pos')),
      duration: seconds(number('duration')),
      width: number('width').toInt(),
      height: number('height').toInt(),
      sourceFps: number('container-fps').toDouble(),
      fps: number('estimated-vf-fps').toDouble(),
      screenRate: number('display-fps').toDouble(),
      smoothing: smoothing,
    );
  }

  Future<bool> _command(List<Object?> command) async => await _connection?.command(command) ?? false;

  @override
  Future<void> open(String address, {Duration start = Duration.zero}) =>
      _command(['loadfile', address, 'replace', -1, 'pause=no,start=${start.asSeconds}']);

  @override
  Future<void> smooth(Quality? best, {int fps = 60}) async {
    final taken = await _command([
      'set_property',
      'vf',
      [
        if (best != null)
          {
            'name': 'vapoursynth',
            'label': 'rife',
            'params': {
              'file': '~~/rife.vpy',
              'user-data': jsonEncode({
                'Quality': best.name,
                'Status': _smoothing.path,
                // For 60 the script looks at the screen: it takes twice the rate of a film where that is shown more evenly
                'Fps_Out': fps == 60 ? 'auto' : fps,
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
