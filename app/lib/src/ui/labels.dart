// The texts for what the program names: parameters, values, errors. What is not known here is shown as the program says it.

import 'package:path/path.dart' as p;

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../model/comparison.dart';
import '../model/device.dart';
import '../model/player_status.dart';
import '../model/smoothing.dart';
import '../ports/player.dart';
import '../ports/rife.dart';
import '../state/devices.dart';
import '../state/options.dart';
import '../state/playback.dart';
import '../state/speed_test.dart';
import 'device_texts.dart';

String paramLabel(L10n l10n, Param param, Options options) => switch (param.name) {
  'fps' => l10n.frameRate,
  'model' => l10n.model,
  'level' => l10n.quality,
  'device' => DeviceTexts(l10n, processor: options['device'] == Device.processorId).label,
  'slowdown' => l10n.slowdown,
  'sound' => l10n.sound,
  'format' => l10n.format,
  _ => param.description,
};

String valueLabel(L10n l10n, Options options, Param param, Object? value) {
  if (options.item(param, value) case final item?) {
    return item.unfinished ? l10n.unfinishedModel('${item.name} ${item.date}') : item.name;
  }
  return switch ((param.name, value)) {
    (_, null) => l10n.unchanged,
    ('fps', final String fps) when fps.endsWith('x') => l10n.times(fps.substring(0, fps.length - 1)),
    ('fps', _) => l10n.fps('$value'),
    ('slowdown', _) => l10n.times('$value'),
    ('level', _) when Preset.of(value) != null => presetLabel(l10n, Preset.of(value)!),
    ('level', final String level) => levelLabel(l10n, level),
    ('sound', 'slow') => l10n.soundSlow,
    ('sound', 'keep') => l10n.soundKeep,
    ('sound', 'none') => l10n.soundNone,
    ('format', 'source') => l10n.formatSource,
    ('format', 'editing') => l10n.formatEditing,
    _ => '$value',
  };
}

/// What of a video its result will not have, as `rife` names it (docs/cli.md).
String notKeptText(L10n l10n, List<String> notKept) => l10n.notKept(
  [
    for (final what in notKept)
      switch (what.split(' ')) {
        ['alpha'] => l10n.alpha,
        ['subtitles'] => l10n.subtitles.toLowerCase(),
        ['chapters'] => l10n.chapters.toLowerCase(),
        ['HDR', 'metadata'] => l10n.hdrMetadata,
        ['Dolby', 'Vision'] => l10n.dolbyVision,
        [final bits, 'bit'] => l10n.depth(bits),
        [final sampling] when sampling.contains(':') => l10n.colourSampling(sampling),
        _ => what,
      },
  ].join(l10n.comma),
);

String presetLabel(L10n l10n, Preset preset) => switch (preset) {
  Preset.smooth => l10n.smoothPreset,
  Preset.balanced => l10n.balanced,
  Preset.quality => l10n.quality,
};

/// `Balanced, Quality`: what these have in common stands beside it.
String presetsText(L10n l10n, List<Preset> presets) => presets.length == Preset.values.length
    ? l10n.allPresets
    : [for (final preset in presets) presetLabel(l10n, preset)].join(l10n.comma);

/// A size of video, by its lines.
String sizeLabel(int lines) => lines == 2160 ? '4K' : '${lines}p';

/// `720 lines, 5 blocks` for `720/4`: the blocks are counted from 0, and 4 is the last one that runs.
String levelLabel(L10n l10n, String level) => switch (level.split('/')) {
  ['all', final block] => l10n.levelAll(_blocks(l10n, block)),
  [final lines, final block] => l10n.levelLines(lines, _blocks(l10n, block)),
  _ => level,
};

String _blocks(L10n l10n, String block) => block == '4' ? l10n.fiveBlocks : l10n.fourBlocks;

String kindLabel(L10n l10n, String kind) => switch (kind) {
  'discrete' => l10n.discrete,
  'integrated' => l10n.integrated,
  'virtual' => l10n.virtualGpu,
  'cpu' => l10n.cpuKind,
  _ => kind,
};

String featureLabel(L10n l10n, Feature feature) => switch (feature.id) {
  'fp16' => l10n.featureFp16,
  'fp16_storage' => l10n.featureFp16Storage,
  'matrix' => l10n.featureMatrix,
  'matrix_int8' => l10n.featureMatrixInt8,
  'cubic' => l10n.featureCubic,
  'on_chip' => l10n.featureOnChip,
  'subgroups' => l10n.featureSubgroups,
  'timestamps' => l10n.featureTimestamps,
  'dsp' => l10n.featureDsp,
  'avx2' => l10n.featureVectors,
  'cores' => l10n.featureCores,
  'small_images' => l10n.featureSmallImages,
  'group_memory' => l10n.featureGroupMemory,
  'shared_in' => l10n.featureSharedIn,
  _ => feature.name,
};

String useLabel(L10n l10n, Feature feature) => switch (feature.use) {
  Use.needed when !feature.present => l10n.useMissing,
  _ when !feature.present => l10n.useAbsent,
  Use.needed || Use.used => l10n.useYes,
  Use.onRequest => l10n.useOnRequest,
  Use.notUsed => l10n.useNo,
};

/// Which kernels the engine runs on [device], and why.
String pathText(L10n l10n, Device device) => switch (device.kernels.split(' ')) {
  _ when device.usesNpu => l10n.pathNpu,
  _ when device.has('dsp') => l10n.pathWithoutNpu,
  ['matrix', final shape] => l10n.pathMatrix(shape),
  _ when device.browser != null => l10n.pathBrowser,
  _ when device.features.any((f) => f.id == 'fp16' && !f.present) => l10n.pathFp32,
  _ => device.has('matrix') ? l10n.pathPlainUnused : DeviceTexts(l10n, processor: device.isProcessor).plainPath,
};

/// Frames per second of the video, and with new frames those that the viewer sees: `24 → 60 fps`.
String rateText(L10n l10n, PlayerStatus status) {
  final source = shortNumber(status.sourceFps);
  if (status.smoothing == null) return l10n.fps(source);
  // A second is too short to count to the last frame
  final seen = status.seen < 0.95 * status.fps ? '${status.seen.round()}' : shortNumber(status.fps);
  return l10n.rateChange(source, seen);
}

/// What happens to the frame rate, in a line.
String motionText(L10n l10n, Playback playback) {
  final Playback(:status) = playback;
  final rate = rateText(l10n, status);
  return switch (playback.motion) {
    Motion.nothing => '',
    Motion.opening => l10n.opening,
    Motion.noPicture => l10n.noPicture,
    Motion.off => rate,
    Motion.preparing => l10n.preparing,
    Motion.smooth => '$rate  ·  ${levelLabel(l10n, status.smoothing!.level)}',
    Motion.slow => '$rate  ·  ${l10n.tooSlow}',
    Motion.enough => l10n.enough(shortNumber(status.sourceFps)),
    Motion.failed => switch (playback) {
      Playback(speedTest: SpeedTest(:final wrong?)) => errorText(l10n, wrong),
      Playback(notSmooth: PlayerException(code: 'not_ready')) => l10n.notReady,
      Playback(notSmooth: PlayerException(code: 'no_model')) => l10n.errorModelMissing,
      Playback(notSmooth: PlayerException(code: 'no_webgpu')) => l10n.errorNoWebGpu,
      Playback(notSmooth: PlayerException(code: 'not_readable')) => l10n.errorNotReadable,
      _ => l10n.notSmooth,
    },
  };
}

String playerErrorText(L10n l10n, PlayerException error, Playback playback) => switch (error.code) {
  'program_missing' => l10n.errorPlayerMissing,
  'no_window' => l10n.errorNoWindow,
  'unknown_format' => l10n.errorUnknownFormat,
  'not_a_video' => l10n.errorUnplayablePage,
  'unplayable' => switch (playback.asked) {
    final asked? when asked.contains('://') && !asked.startsWith('content:') =>
      playback.handheld == null ? l10n.errorUnplayableLink : l10n.errorUnplayablePage,
    _ => l10n.errorUnplayable,
  },
  'untrusted' => l10n.errorUntrusted(folderOf(playback.asked!)),
  _ => l10n.playerEnded,
};

/// [processor]: whether that computed.
String errorText(L10n l10n, RifeException error, {bool processor = false}) => switch (error.code) {
  'program_missing' => l10n.errorProgramMissing,
  'ffmpeg_missing' => l10n.errorFfmpegMissing,
  'model_missing' => l10n.errorModelMissing,
  'no_device' => DeviceTexts.none(l10n),
  'no_webgpu' => l10n.errorNoWebGpu,
  'no_encoder' => l10n.errorNoEncoder,
  'input_missing' => l10n.errorInputMissing,
  'input_unreadable' => l10n.errorInputUnreadable,
  'rate_reached' => l10n.errorRateReached,
  'dolby_vision_only' => l10n.errorDolbyVisionOnly,
  'output_exists' => l10n.errorOutputExists,
  'output_unwritable' => l10n.errorOutputUnwritable,
  'disk_full' => l10n.errorDiskFull,
  'device_failed' => DeviceTexts(l10n, processor: processor).failed,
  'device_busy' => l10n.errorDeviceBusy,
  'wrong_picture' => l10n.errorWrongPicture,
  'no_connection' => l10n.errorNoConnection,
  'download_damaged' => l10n.errorDownloadDamaged,
  'program_too_old' => l10n.errorProgramTooOld,
  'curl_missing' => l10n.errorCurlMissing,
  'codec_unknown' => l10n.errorCodecUnknown,
  'player_running' => l10n.errorPlayerRunning,
  'parts_missing' => l10n.errorPartsMissing,
  'setup_damaged' => l10n.errorSetupDamaged,
  'plugin_not_loaded' => l10n.errorPluginNotLoaded,
  'no_new_frames' || 'player_failed' => l10n.errorNoNewFrames,
  'sound_unknown' => l10n.errorSoundUnknown,
  _ => error.message,
};

/// Why [device] cannot make new frames, if so: the code of the error and its text. [test]: that of the device.
({String code, String text})? troubleOf(L10n l10n, Devices devices, Device? device, SpeedTest test) =>
    switch (devices.failure ?? test.wrong ?? test.failure) {
      _ when devices.failure == null && device?.missing != null => (
        code: 'no_device',
        text: l10n.cannotRun(device!.missing!),
      ),
      final failure? => (code: failure.code, text: errorText(l10n, failure, processor: test.processor)),
      _ => test.noModel ? (code: 'no_model', text: l10n.errorModelMissing) : null,
    };

/// [value] with at most [digits] decimals: `60`, `23.98`.
String shortNumber(num value, {int digits = 2}) =>
    value.toStringAsFixed(digits).replaceFirst(RegExp(r'\.0+$|(?<=\.\d+)0+$'), '');

/// `1:05`, `1:02:05`, or with [fraction] `1:05.32`.
String timeText(Duration time, {bool fraction = false}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final hours = time.inHours;
  final minutes = '${hours > 0 ? '$hours:${two(time.inMinutes % 60)}' : time.inMinutes}:${two(time.inSeconds % 60)}';
  return fraction ? '$minutes.${two(time.inMilliseconds % 1000 ~/ 10)}' : minutes;
}

/// The name of a language in itself, from the codes that files have; the code of any other one.
String? languageName(String? code) => switch (code?.toLowerCase().split('-').first) {
  null || '' || 'und' => null,
  'en' || 'eng' => 'English',
  'zh' || 'chi' || 'zho' || 'cmn' => '中文',
  'yue' => '粵語',
  'ja' || 'jpn' => '日本語',
  'ko' || 'kor' => '한국어',
  'de' || 'ger' || 'deu' => 'Deutsch',
  'fr' || 'fre' || 'fra' => 'Français',
  'es' || 'spa' => 'Español',
  'pt' || 'por' => 'Português',
  'it' || 'ita' => 'Italiano',
  'nl' || 'dut' || 'nld' => 'Nederlands',
  'pl' || 'pol' => 'Polski',
  'ru' || 'rus' => 'Русский',
  'uk' || 'ukr' => 'Українська',
  'tr' || 'tur' => 'Türkçe',
  'ar' || 'ara' => 'العربية',
  'hi' || 'hin' => 'हिन्दी',
  'th' || 'tha' => 'ไทย',
  'vi' || 'vie' => 'Tiếng Việt',
  'id' || 'ind' => 'Bahasa Indonesia',
  _ => code,
};

/// The name of a file. A web page knows the files that it was given only by numbers, and the name stands behind the `#`.
String fileName(String address) => address.startsWith('blob:')
    ? Uri.decodeComponent(address.substring(address.indexOf('#') + 1))
    : p.windows.basename(address);

/// The folder of a file, with either system's separators; the site of a link.
String folderOf(String address) =>
    address.contains('://') ? Uri.tryParse(address)?.host ?? '' : p.windows.dirname(address);

/// Where a video is, to tell it from another one with the same [title]: its folder, and its name where the title is another one. null: Android gives
/// a file from another app without its folder.
String? placeText(String address, String title) {
  if (address.startsWith('content://')) return null;
  final named = [p.windows.basename(address), p.windows.basenameWithoutExtension(address)].contains(title);
  return named || address.contains('://') ? folderOf(address) : address;
}

String bytesText(L10n l10n, int bytes) {
  final megabytes = bytes / (1 << 20);
  return megabytes < 1024
      ? l10n.megabytes(shortNumber(megabytes, digits: megabytes < 10 ? 1 : 0))
      : l10n.gigabytes((megabytes / 1024).toStringAsFixed(2));
}

/// How high the subtitles are: 0 is where they normally are.
String heightText(L10n l10n, double percent) => switch (percent.round()) {
  0 => l10n.bottom,
  100 => l10n.top,
  final height => '$height%',
};

/// That the GPU or the processor has another speed than when it was last measured, if that has changed a preset for videos at [fps]; null: nothing.
String? changeText(L10n l10n, SpeedTest test, int fps) {
  final change = test.change;
  if (change == null || test.levelSizes.every((lines) => change.at(lines, fps).isEmpty)) return null;
  final slowdown = change.slowdown;
  final percent = (100 * (slowdown > 1 ? 1 - 1 / slowdown : 1 / slowdown - 1)).round();
  if (percent == 0) return null;
  final texts = DeviceTexts(l10n, processor: test.processor);
  return slowdown > 1 ? texts.slower(percent) : texts.faster(percent);
}

String rightLabel(L10n l10n, RightHalf right) => right == RightHalf.memc ? l10n.memc : rightName(l10n, right);

/// The same for a button.
String rightName(L10n l10n, RightHalf right) => right == RightHalf.film ? l10n.filmAsItIs : right.name.toUpperCase();
