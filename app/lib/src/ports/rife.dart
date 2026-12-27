import 'dart:typed_data';

import '../model/action.dart';
import '../model/video_info.dart';

/// How far a running action is.
typedef RunProgress = ({double fraction, Duration? remaining});

/// Why an action failed: a stable code of docs/cli.md and a sentence in English.
class RifeException implements Exception {
  final String code;
  final String message;
  const RifeException(this.code, this.message);

  @override
  String toString() => '$code: $message';
}

/// The program `rife`: runs actions by id. A process on the desktop; in a browser it would be a WebAssembly module.
abstract interface class Rife {
  /// Runs [action] and returns its result, or throws a [RifeException]. Completing [abort] cancels it. An existing output is
  /// replaced only with [replace]; with [dryRun] nothing is written, and the result is the plan. [onNotKept] hears before the work begins what of the input the result will not have: `alpha`, `4:4:4`,
  /// `12 bit`, `subtitles`. [onFields]: everything that a line of the progress says; what else than the progress, stands in docs/cli.md.
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  });

  /// Pictures of the video [input] as RGBA rows from the top, [fps] of them per second of the video, from [start] to its end.
  Stream<Uint8List> frames(
    String input, {
    required Duration start,
    required double fps,
    required int width,
    required int height,
  });
}

extension Probe on Rife {
  Future<VideoInfo> probe(String path) async => VideoInfo.fromJson(await run('video.probe', {'input': path}));
}
