import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../model/video_info.dart';
import 'folders.dart';
import 'mpv_connection.dart';

/// Small pictures from anywhere in the file that plays, from a second mpv without a window: its decoder jumps about while the first one plays
/// on. It ends by itself half a minute after the last picture (player/glance.lua), also when this program is gone.
class MpvGlance {
  static int _starts = 0;

  final String _program;
  final Folders _folders;
  MpvGlance(this._program, this._folders);

  Future<_Opened?>? _opened;
  String? _path;

  /// Only the latest question counts: the pointer is somewhere else by the time the earlier ones are answered.
  Object? _asked;
  Future<void> _last = Future.value();

  Future<Uint8List?> at(String path, Duration time) {
    final asked = _asked = Object();
    final answer = _last.then((_) => asked == _asked ? _picture(path, time) : null);
    _last = answer.then((_) {}, onError: (_) {});
    return answer;
  }

  Future<Uint8List?> _picture(String path, Duration time) async {
    var opened = await _opened;
    if (opened == null || _path != path || !opened.running) {
      await close();
      _path = path;
      opened = await (_opened = _Opened.start(_program, _folders, path, 'rife-kit-glance-$pid-${_starts++}'));
    }
    return opened?.picture(time);
  }

  Future<void> close() async {
    final opened = await _opened;
    _opened = null;
    await opened?.close();
  }
}

class _Opened {
  final MpvConnection _mpv;
  final File _file;
  final StreamIterator<Object?> _shown;
  bool running = true;
  _Opened(this._mpv, this._file)
    : _shown = StreamIterator(_mpv.events.where((event) => event['event'] == 'playback-restart'));

  static Future<_Opened?> start(String program, Folders folders, String path, String name) async {
    final address = Platform.isWindows ? '\\\\.\\pipe\\$name' : p.join(Directory.systemTemp.path, name);
    final process = await Process.start(program, [
      '--no-config',
      '--script=${p.join(folders.program, 'player', 'settings', 'glance.lua')}',
      '--input-ipc-server=$address',
      for (final off in [
        'load-scripts',
        'osc',
        'ytdl',
        'audio',
        'sub',
        'terminal',
        'hr-seek',
        'cache',
        'resume-playback',
        'autoload-files',
      ])
        '--$off=no',
      '--vo=null',
      '--pause',
      '--keep-open=always',
      // The decoder for the film stays free, and nothing is decoded that is not shown
      '--hwdec=no',
      '--vd-lavc-threads=2',
      '--vd-lavc-skiploopfilter=all',
      '--vd-lavc-fast=yes',
      '--demuxer-readahead-secs=0',
      '--demuxer-max-bytes=1MiB',
      '--vf=lavfi=[scale=480:-2]',
      '--screenshot-format=jpg',
      '--',
      path,
    ], environment: folders.environment);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    var running = true;
    _Opened? opened;
    unawaited(
      process.exitCode.then((_) {
        running = false;
        opened?.running = false;
        if (!Platform.isWindows && File(address).existsSync()) File(address).deleteSync();
      }),
    );
    try {
      final mpv = await MpvConnection.open(address, const [], running: () => running);
      opened = _Opened(mpv, File(p.join(folders.cache, '$name.jpg')));
      // Its first picture may be there already, and then nothing tells it
      for (var i = 0; running && i < 200 && await mpv.property('time-pos') == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return running ? opened : null;
    } on IOException {
      return null;
    }
  }

  Future<Uint8List?> picture(Duration at) async {
    if (!await _mpv.command(['seek', at.asSeconds, 'absolute+keyframes'])) return null;
    if (!await _shown.moveNext().timeout(const Duration(seconds: 5), onTimeout: () => false)) return null;
    if (!await _mpv.command(['screenshot-to-file', _file.path, 'video'])) return null;
    return _file.readAsBytes();
  }

  Future<void> close() async {
    await _mpv.command(['quit']);
    await _mpv.close();
    if (_file.existsSync()) _file.deleteSync();
  }
}
