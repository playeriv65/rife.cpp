import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:path/path.dart' as p;

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../ports/rife.dart';
import 'mpv_library.dart';
import 'phone.dart';

/// The program `rife` on a phone, where [_rife] starts it: it gets paths instead of the addresses that Android's picker gives, and works on while another
/// app is open.
class PhoneRife implements Rife {
  final Rife _rife;
  final Phone _phone;
  PhoneRife(this._rife, this._phone);

  static const _makesVideos = {'video.interpolate', 'video.slow_motion'};

  Future<String> _fileOf(String address) async {
    if (!address.startsWith('content://')) return address;
    return await _phone.fileOf(address) ??
        (throw const RifeException('input_unreadable', 'It is not on this phone, or RIFE Kit may not read videos.'));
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
    final given = {
      for (final MapEntry(:key, :value) in arguments.entries) key: value is String ? await _fileOf(value) : value,
      // As fast as in the player
      if (action == 'device.presets') 'gpu_mhz': MpvLibrary.megahertz,
    };
    if (!_makesVideos.contains(action)) {
      return _rife.run(
        action,
        given,
        replace: replace,
        dryRun: dryRun,
        onProgress: onProgress,
        onNotKept: onNotKept,
        onFields: onFields,
        abort: abort,
      );
    }
    final cancelled = Completer<void>();
    final notification = _phone.cancelled.listen((_) => cancelled.isCompleted ? null : cancelled.complete());
    unawaited(abort?.then((_) => cancelled.isCompleted ? null : cancelled.complete()));
    final title = p.basename(given['input']! as String);
    final locale = PlatformDispatcher.instance.locale;
    final cancel = lookupL10n(L10n.delegate.isSupported(locale) ? locale : const Locale('en')).cancel;
    await _phone.work(title, 0, cancel: cancel);
    try {
      final result = await _rife.run(
        action,
        given,
        replace: replace,
        dryRun: dryRun,
        onProgress: (progress) {
          _phone.work(title, progress.fraction, cancel: cancel);
          onProgress?.call(progress);
        },
        onNotKept: onNotKept,
        abort: cancelled.future,
      );
      if (result['output'] case final String output) await _phone.publish(output);
      return result;
    } finally {
      await notification.cancel();
      await _phone.rest();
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
    yield* _rife.frames(await _fileOf(input), start: start, fps: fps, width: width, height: height);
  }
}
