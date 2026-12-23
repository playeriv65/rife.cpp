// Stands in for the program `rife` with the contract of docs/cli.md. The videos are made with ffmpeg (RIFE_FFMPEG, or on
// the PATH; ffprobe beside it), new frames with its filter minterpolate. Some names of inputs need no ffmpeg:
// `fail-<code>.mp4` fails with that code, `crash.mp4` ends without a result, `slow.mp4` takes ten seconds.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'contract.dart' as contract;

class Failure implements Exception {
  final String code;
  final String message;
  const Failure(this.code, this.message);
}

const _notRun = {'bad_argument', 'ffmpeg_missing', 'model_missing', 'no_device', 'no_encoder'};

/// The ffmpeg that ships for Windows (tool/build_ffmpeg.sh) has neither mpeg4 nor minterpolate; there the videos only repeat
/// frames.
final _encoder = Platform.isWindows ? 'h264_mf' : 'mpeg4';
final _newFrames = Platform.isWindows ? 'fps' : 'minterpolate';

late final Set<String> _options;
final _cancelled = Completer<Never>();

Future<void> main(List<String> args) async {
  _options = args.where((a) => a.startsWith('--')).toSet();
  if (_options.contains('--watch-stdin')) {
    stdin.listen(null, onDone: () => _cancelled.completeError(const Failure('cancelled', 'cancelled')));
  }
  _cancelled.future.ignore();
  Map<String, Object?> result;
  try {
    final values = {
      for (final arg in args.skip(1).where((a) => !a.startsWith('--')))
        arg.substring(0, arg.indexOf('=')): arg.substring(arg.indexOf('=') + 1),
    };
    result = {
      'ok': true,
      ...await Future.any([_run(args.first, values), _cancelled.future]),
    };
  } on Failure catch (e) {
    result = {
      'ok': false,
      'error': {'code': e.code, 'message': e.message},
    };
    exitCode = _notRun.contains(e.code) ? 2 : 1;
  }
  final out = args.first == 'video.frames' ? stderr : stdout;
  out.writeln(jsonEncode(result));
  await out.flush();
  exit(exitCode);
}

Future<Map<String, Object?>> _run(String id, Map<String, String> values) async {
  if (id == 'actions') return {'version': '0.0.0', 'actions': contract.actions};
  if (contract.lists[id] case final items?) return {'items': items};
  final action = contract.actions.where((a) => a['id'] == id).firstOrNull;
  if (action == null) throw Failure('bad_argument', 'unknown action $id');
  final known = ((action['parameters'] as Map)['properties'] as Map).keys.toSet();
  if (values.keys.toSet().difference(known) case Set(isEmpty: false, :final first)) {
    throw Failure('bad_argument', 'unknown parameter $first');
  }
  if (id == 'device.describe') return contract.describe(values['device'] ?? '0');
  if (id == 'device.rates') return contract.rates;
  if (id == 'device.benchmark') {
    for (var i = 0; i <= 10; i++) {
      if (_options.contains('--progress')) stderr.writeln(jsonEncode({'progress': i / 10}));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return {'items': contract.speeds(int.parse(values['height'] ?? '1080'))};
  }
  final input = values['input'] ?? (throw const Failure('bad_argument', 'input is missing'));
  final name = p.basenameWithoutExtension(input);
  if (name.startsWith('fail-')) throw Failure(name.substring(5), 'as the name of the input asks');
  if (name == 'crash') {
    stderr.writeln('Segmentation fault');
    await stderr.flush();
    exit(139);
  }
  if (!File(input).existsSync()) throw Failure('input_missing', '$input does not exist');
  return switch (id) {
    'video.probe' => _probe(input),
    'video.frames' => _frames(input, values),
    _ => _write(id, input, values),
  };
}

String get _ffmpeg => Platform.environment['RIFE_FFMPEG'] ?? 'ffmpeg';

Future<Map<String, Object?>> _probe(String input) async {
  final name = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
  final folder = p.dirname(_ffmpeg);
  final probe = await Process.run(folder == '.' ? name : p.join(folder, name), [
    ...['-v', 'error', '-of', 'json', '-show_streams', '-show_format', input],
  ]);
  final json = jsonDecode(probe.stdout as String) as Map;
  final streams = (json['streams'] as List? ?? const []).cast<Map>();
  final video = streams.where((s) => s['codec_type'] == 'video').firstOrNull;
  if (video == null) throw Failure('input_unreadable', '$input: ${probe.stderr}');
  final fps = _fraction(video['avg_frame_rate'] as String);
  final duration = double.parse((video['duration'] ?? (json['format'] as Map)['duration']) as String);
  return {
    'width': video['width'],
    'height': video['height'],
    'fps': fps,
    'duration_s': duration,
    'frames': (fps * duration).round(),
    'codec': video['codec_name'],
    'bits': 8,
    'size_mb': File(input).lengthSync() / 1e6,
    'sound': streams.any((s) => s['codec_type'] == 'audio'),
  };
}

double _fraction(String text) {
  final parts = text.split('/').map(double.parse).toList();
  return parts.length == 1 ? parts[0] : parts[0] / parts[1];
}

Future<Map<String, Object?>> _write(String id, String input, Map<String, String> values) async {
  double number(String name, double fallback) => values[name] == null ? fallback : double.parse(values[name]!);
  final name = p.basenameWithoutExtension(input);
  final slow = name == 'slow';
  final info = slow ? const {'fps': 24.0, 'duration_s': 10.0} : await _probe(input);
  final fps = info['fps'] as double;
  final duration = info['duration_s'] as double;
  final slowdown = id == 'video.slow_motion' ? number('slowdown', 2) : 1.0;
  final rate = switch (values['fps'] ?? (id == 'video.interpolate' ? '60' : '1x')) {
    final String text when text.endsWith('x') => fps * double.parse(text.substring(0, text.length - 1)),
    final text => _fraction(text),
  };
  String short(num n) => n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  final start = number('start_s', 0);
  final end = number('end_s', duration);
  const keyFrames = 2.0; // seconds between key frames, as in the clips of the tests
  final keyFrame = ((start + 1e-3) / keyFrames).floor() * keyFrames;
  final copies = (start - keyFrame).abs() < 1e-3;

  List<String> encode({num mbps = 8}) => ['-c:v', _encoder, '-b:v', '${mbps}M', '-pix_fmt', 'yuv420p'];
  final (addition, length, before, after) = switch (id) {
    'video.interpolate' => (
      '${short(rate)}fps',
      duration,
      const <String>[],
      ['-vf', '$_newFrames=fps=$rate', ...encode(), '-c:a', 'copy'],
    ),
    'video.slow_motion' => (
      'slow${short(slowdown)}x',
      duration * slowdown,
      const <String>[],
      [
        ...['-vf', 'setpts=$slowdown*PTS,$_newFrames=fps=$rate', ...encode()],
        ...switch (values['sound'] ?? 'slow') {
          'none' => const ['-an'],
          'keep' => const ['-c:a', 'copy'],
          _ => ['-af', List.filled((math.log(slowdown) / math.ln2).round(), 'atempo=0.5').join(',')],
        },
      ],
    ),
    'video.compress' => (
      values['codec'] ?? 'h264',
      duration,
      const <String>[],
      encode(
        mbps: values['size_mb'] == null
            ? const {'high': 8, 'low': 2}[values['quality']] ?? 4
            : number('size_mb', 0) * 8 / duration,
      ),
    ),
    _ => (
      'cut',
      end - start,
      ['-ss', '$start'],
      [
        ...['-t', '${end - start}'],
        ...copies ? const ['-c', 'copy'] : [...encode(), '-c:a', 'copy'],
      ],
    ),
  };

  final output = values['output'] ?? p.join(p.dirname(input), '${name}_$addition.mp4');
  final result = {
    'output': output,
    'frames': (length * rate).round(),
    'fps': rate,
    'duration_s': length,
    'codec': values['codec'] ?? 'h264',
    if (id == 'video.cut') ...{'encoded_s': copies ? 0 : length, 'key_frame_s': keyFrame},
  };
  if (_options.contains('--dry-run')) return {...result, 'size_mb': info['size_mb'], 'expected_s': length};
  if (File(output).existsSync() && !_options.contains('--yes')) {
    throw Failure('output_exists', '$output exists; use --yes to replace it');
  }

  final part = File(p.join(p.dirname(output), '.${p.basename(output)}.part'));
  final watch = Stopwatch()..start();
  void report(double progress) {
    if (!_options.contains('--progress')) return;
    final elapsed = watch.elapsedMilliseconds / 1000;
    stderr.writeln(
      jsonEncode({'progress': progress, if (progress > 0.05) 'remaining_s': elapsed / progress * (1 - progress)}),
    );
  }

  Process? process;
  try {
    if (slow) {
      part.createSync();
      for (var i = 0; i < 100; i++) {
        report(i / 100);
        await Future.any([Future<void>.delayed(const Duration(milliseconds: 100)), _cancelled.future]);
      }
    } else {
      process = await _start([
        ...['-y', '-v', 'error', '-progress', 'pipe:1', ...before, '-i', input, ...after, '-f', 'mp4', part.path],
      ]);
      final errors = process.stderr.transform(utf8.decoder).join();
      final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (line.split('=') case ['out_time_us', final time] when time != 'N/A') {
          report((int.parse(time) / 1e6 / length).clamp(0, 1));
        }
      });
      final status = await Future.any([process.exitCode, _cancelled.future]);
      await lines.cancel();
      if (status != 0) throw Failure('ffmpeg_failed', await errors);
    }
    part.renameSync(output);
  } on Failure {
    process?.kill();
    await process?.exitCode;
    if (part.existsSync()) part.deleteSync();
    rethrow;
  }
  return {...result, 'size_mb': File(output).lengthSync() / 1e6};
}

Future<Process> _start(List<String> args) async {
  try {
    return await Process.start(_ffmpeg, args);
  } on ProcessException {
    throw Failure('ffmpeg_missing', '$_ffmpeg was not found');
  }
}

Future<Map<String, Object?>> _frames(String input, Map<String, String> values) async {
  final start = double.parse(values['start_s'] ?? '0');
  final process = await _start([
    ...['-v', 'error', '-i', input, '-an'],
    ...[
      '-vf',
      'fps=${values['fps']}:round=up,trim=start=${start - 1e-3},setpts=PTS-STARTPTS,scale=${values['width']}:${values['height']}',
    ],
    ...['-f', 'rawvideo', '-pix_fmt', 'rgba', 'pipe:1'],
  ]);
  try {
    final errors = process.stderr.transform(utf8.decoder).join();
    await Future.any([stdout.addStream(process.stdout), _cancelled.future]);
    if (await process.exitCode != 0) throw Failure('ffmpeg_failed', await errors);
  } finally {
    process.kill();
  }
  return const {};
}
