import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../model/action.dart';
import '../model/video_info.dart';
import '../ports/rife.dart';
import 'folders.dart';

/// `rife` as a process per action, spoken to as docs/cli.md says.
class ProcessRife implements Rife {
  final String program;
  final Map<String, String> environment;

  /// Hears what the engine, the driver and ffmpeg print beside the result.
  final void Function(String line)? _said;
  const ProcessRife(this.program, {this.environment = const {}, this._said});

  /// The program that `RIFE_PROGRAM` names, or the one in the folder `tools` beside this one.
  ProcessRife.of(Folders folders, {void Function(String line)? said})
    : this(
        Platform.environment['RIFE_PROGRAM'] ?? folders.tool('rife', 'tools'),
        environment: folders.environment,
        said: said,
      );

  Future<Process> _start(String action, Map<String, Object> arguments, [List<String> options = const []]) async {
    try {
      // Standard input stays open until the action is cancelled or this program ends, however it ends.
      return await Process.start(program, [
        action,
        for (final MapEntry(:key, :value) in arguments.entries) '$key=$value',
        '--watch-stdin',
        ...options,
      ], environment: environment);
    } on ProcessException catch (e) {
      throw RifeException('program_missing', '$program: ${e.message}');
    }
  }

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  }) async {
    final process = await _start(action, arguments, ['--progress', if (replace) '--yes', if (dryRun) '--dry-run']);
    unawaited(abort?.then((_) => process.stdin.close()));
    final other = <String>[]; // what a crash leaves behind
    final (output, _) = await (
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
        if (_decode(line) case {'progress': final num progress} && final json) {
          if (json['not_kept'] case final List<Object?> lost) onNotKept?.call(lost.cast());
          onFields?.call(json);
          final remaining = json['remaining_s'] as num?;
          onProgress?.call((fraction: progress.toDouble(), remaining: remaining == null ? null : seconds(remaining)));
        } else {
          other.add(line);
          _said?.call(line);
        }
      }),
    ).wait;
    final status = await process.exitCode;
    if (status < 0 || status > 2) _said?.call('$action: exit status $status');
    return switch (_decode(output)) {
      {'ok': true} && final result => result,
      {'error': {'code': final String code, 'message': final String message}} => throw RifeException(code, message),
      _ => throw RifeException('internal', other.isEmpty ? 'exit status $status' : other.join('\n')),
    };
  }

  static Json? _decode(String text) {
    try {
      return jsonDecode(text) as Json;
    } on FormatException {
      return null;
    }
  }

  @override
  Stream<Uint8List> frames(
    String input, {
    required Duration start,
    required double fps,
    required int width,
    required int height,
  }) async* {
    final process = await _start('video.frames', {
      'input': input,
      'start_s': start.asSeconds,
      'fps': fps,
      'width': width,
      'height': height,
      'output': '-',
    });
    try {
      final result = process.stderr.transform(utf8.decoder).join();
      var frame = Uint8List(width * height * 4);
      var filled = 0;
      await for (final chunk in process.stdout) {
        for (var read = 0; read < chunk.length;) {
          final n = (chunk.length - read).clamp(0, frame.length - filled);
          frame.setRange(filled, filled + n, chunk, read);
          read += n;
          filled += n;
          if (filled == frame.length) {
            yield frame;
            frame = Uint8List(frame.length);
            filled = 0;
          }
        }
      }
      if (_decode(await result) case {'error': {'code': final String code, 'message': final String message}}) {
        throw RifeException(code, message);
      }
    } finally {
      await process.stdin.close();
    }
  }
}
