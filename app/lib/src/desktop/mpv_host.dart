import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/player_status.dart';
import '../ports/player.dart';
import 'folders.dart';
import 'new_frames.dart';

/// Where mpv runs: a process of its own, or on a phone a library in this one. `MpvPlayer` speaks to both over the same connection.
abstract interface class MpvHost {
  /// The address of a connection with this [name], for mpv's `input-ipc-server`.
  String address(String name);

  /// Starts it with these [options], which come after those of our settings, and with its picture in [picture]. What it returns completes when
  /// mpv has ended, with what it said last.
  Future<({Future<String> ended})> start(Map<String, String> options, int picture);

  /// The filter for new frames that it has. [files]: where those that it needs may be, without an ending.
  NewFrames newFrames(String files);

  /// The screen, where mpv does not know it.
  Screen? get screen;

  /// How the film at [address] is called, where the address does not tell.
  Future<String?> titleOf(String address);

  /// Another mpv for pictures from the film; null where there can be only one.
  String? get secondProgram;
}

/// The program mpv.
class MpvProcess implements MpvHost {
  final String program;
  final Folders _folders;

  /// Whether this mpv is ours, which has the filter for new frames in it. That of the system needs VapourSynth.
  final bool _own;

  /// The mpv in the folder `player` beside this program, or on Linux without one that of the system; `RIFE_MPV` names another
  /// program instead. The settings are always ours.
  factory MpvProcess(Folders folders) {
    final mpv = folders.tool('mpv', 'player');
    final own = Platform.isWindows || File(mpv).existsSync();
    return MpvProcess._(Platform.environment['RIFE_MPV'] ?? (own ? mpv : 'mpv'), folders, own);
  }
  MpvProcess._(this.program, this._folders, this._own);

  @override
  String address(String name) => Platform.isWindows ? '\\\\.\\pipe\\$name' : p.join(Directory.systemTemp.path, name);

  @override
  Future<({Future<String> ended})> start(Map<String, String> options, int picture) async {
    final Process process;
    try {
      process = await Process.start(program, [
        '--config-dir=${p.join(_folders.program, 'player', 'settings')}',
        for (final MapEntry(:key, :value) in options.entries) '--$key=$value',
        '--wid=$picture',
        // With a window from the start mpv ends when ours is gone, also after a crash of this program
        '--force-window=immediate',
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
    return (ended: process.exitCode.then((code) => 'exit status $code\n${said.join('\n')}'));
  }

  @override
  NewFrames newFrames(String files) => _own
      ? RifeFilter(
          library: p.join(_folders.program, 'player', Platform.isWindows ? 'rife-kit.dll' : 'librife-kit.so'),
          cache: _folders.kernels,
        )
      : VapourSynthFilter(files);

  @override
  Screen? get screen => null;

  @override
  Future<String?> titleOf(String address) async => null;

  @override
  String get secondProgram => program;
}
