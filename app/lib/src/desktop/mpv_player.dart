import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../model/player_status.dart';
import '../model/video_info.dart';
import '../ports/player.dart';
import 'mpv_connection.dart';
import 'mpv_input.dart';

/// mpv as a process that shows its picture in our window, spoken to over its JSON IPC.
class MpvPlayer implements Player {
  final String program;

  /// Folder with the settings, scripts and fonts that mpv uses instead of the user's own.
  final String settings;
  MpvPlayer(this.program, this.settings);

  /// The mpv that `RIFE_MPV` names, else the one in the folder `player` beside this program, else on Linux that of the
  /// system. The settings are always ours.
  factory MpvPlayer.find() {
    final player = p.join(File(Platform.resolvedExecutable).parent.path, 'player');
    final own = p.join(player, Platform.isWindows ? 'mpv.exe' : 'mpv');
    return MpvPlayer(
      Platform.environment['RIFE_MPV'] ?? (Platform.isWindows || File(own).existsSync() ? own : 'mpv'),
      p.join(player, 'settings'),
    );
  }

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
  ];
  static const _frequent = ['time-pos', 'estimated-vf-fps', 'frame-drop-count', 'vo-delayed-frame-count'];

  static int _starts = 0;
  MpvConnection? _connection;
  MpvInput? _input;
  bool _quitting = false;

  @override
  Future<Stream<PlayerStatus>> start(int window) async {
    _quitting = false;
    final name = 'rife-panel-$pid-${_starts++}';
    final address = Platform.isWindows ? '\\\\.\\pipe\\$name' : p.join(Directory.systemTemp.path, name);
    final Process process;
    try {
      process = await Process.start(program, [
        '--config-dir=$settings',
        '--input-ipc-server=$address',
        '--wid=$window',
        '--idle=yes',
        // With a window from the start mpv ends when ours is gone, also after a crash of this program
        '--force-window=immediate',
        '--msg-level=all=warn',
      ]);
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

    final status = StreamController<PlayerStatus>();
    final values = <String, Object?>{};
    void tell() => status.add(_status(values));
    Future<void> follow() async {
      await for (final event in connection.events) {
        switch (event) {
          case {'event': 'property-change', 'name': final String name}:
            values[name] = event['data'];
            tell();
          case {'event': 'end-file', 'reason': 'error'}:
            status.addError(PlayerException('unplayable', event['file_error'] as String? ?? ''));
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
        values[name] = await connection.command(['get_property', name]);
      }
      if (_connection == connection) tell();
    });
    return status.stream;
  }

  static PlayerStatus _status(Map<String, Object?> values) {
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
      dropped: number('frame-drop-count').toInt(),
      delayed: number('vo-delayed-frame-count').toInt(),
    );
  }

  @override
  Future<void> open(String address, {Duration start = Duration.zero}) async =>
      _connection?.command(['loadfile', address, 'replace', -1, 'pause=no,start=${start.asSeconds}']);

  @override
  Future<void> quit() async {
    _quitting = true;
    await _connection?.command(['quit']);
  }

  @override
  void pointer(PointerEvent event, double pixelRatio) => _input?.pointer(event, pixelRatio);

  @override
  void key(KeyEvent event) => _input?.key(event);
}
