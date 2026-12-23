// The texts for what the program names: parameters, values, errors. What is not known here is shown as the program says it.

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../model/video_info.dart';
import '../ports/rife.dart';
import '../state/options.dart';

String paramLabel(L10n l10n, Param param) => switch (param.name) {
  'fps' => l10n.frameRate,
  'model' => l10n.model,
  'quality' => l10n.quality,
  'device' => l10n.gpu,
  'slowdown' => l10n.slowdown,
  'sound' => l10n.sound,
  'codec' => l10n.codec,
  'size_mb' => l10n.sizeLimit,
  _ => param.description,
};

String valueLabel(L10n l10n, Options options, Param param, Object? value) {
  if (options.item(param, value) case final item?) {
    return item.unfinished ? l10n.unfinishedModel(item.name) : item.name;
  }
  return switch ((param.name, value)) {
    ('size_mb', null) => l10n.unlimited,
    (_, null) => l10n.unchanged,
    ('fps', final String fps) when fps.endsWith('x') => l10n.times(fps.substring(0, fps.length - 1)),
    ('fps', _) => l10n.fps('$value'),
    ('slowdown', _) => l10n.times('$value'),
    ('start_s' || 'end_s', final num time) => timeText(seconds(time), fraction: true),
    ('size_mb', _) => l10n.megabytes('$value'),
    ('quality', 'fastest') => l10n.fastest,
    ('quality', 'fast') => l10n.fast,
    ('quality', 'balanced') => l10n.balanced,
    ('quality', 'high') => l10n.high,
    ('quality', 'best') => l10n.best,
    ('quality', 'medium') => l10n.medium,
    ('quality', 'low') => l10n.low,
    ('sound', 'slow') => l10n.soundSlow,
    ('sound', 'keep') => l10n.soundKeep,
    ('sound', 'none') => l10n.soundNone,
    _ => '$value',
  };
}

String errorText(L10n l10n, RifeException error) => switch (error.code) {
  'program_missing' => l10n.errorProgramMissing,
  'ffmpeg_missing' => l10n.errorFfmpegMissing,
  'model_missing' => l10n.errorModelMissing,
  'no_device' => l10n.errorNoDevice,
  'no_encoder' => l10n.errorNoEncoder,
  'input_missing' => l10n.errorInputMissing,
  'input_unreadable' => l10n.errorInputUnreadable,
  'rate_reached' => l10n.errorRateReached,
  'output_exists' => l10n.errorOutputExists,
  'output_unwritable' => l10n.errorOutputUnwritable,
  'disk_full' => l10n.errorDiskFull,
  'device_failed' => l10n.errorDeviceFailed,
  'wrong_picture' => l10n.errorWrongPicture,
  _ => error.message,
};

/// [value] with at most [digits] decimals: `60`, `23.98`.
String shortNumber(num value, {int digits = 2}) => value.toStringAsFixed(digits).replaceFirst(RegExp(r'\.?0+$'), '');

/// `1:05`, or with [fraction] `1:05.32`.
String timeText(Duration time, {bool fraction = false}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final minutes = '${time.inMinutes}:${two(time.inSeconds % 60)}';
  return fraction ? '$minutes.${two(time.inMilliseconds % 1000 ~/ 10)}' : minutes;
}
