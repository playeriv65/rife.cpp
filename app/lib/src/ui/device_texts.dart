import 'package:flutter/foundation.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/shortfall.dart';

/// The texts about what computes the new frames. They are others where that is the processor, and nothing else decides which of them are shown.
class DeviceTexts {
  final L10n _l10n;
  final bool _processor;
  const DeviceTexts(this._l10n, {required this._processor});

  String get label => _processor ? _l10n.processorLabel : _l10n.gpu;
  String get plainPath => _processor ? _l10n.processorPath : _l10n.pathPlain;

  /// [percent]: of its time.
  String heavy(int percent) => _processor ? _l10n.processorHeavy(percent) : _l10n.heavy(percent);
  String get handTooSlow => _processor ? _l10n.processorHandTooSlow : _l10n.handTooSlow;
  String get allTooSlow => _processor ? _l10n.processorAllTooSlow : _l10n.allTooSlow;

  /// Why new frames are missing.
  String shortfall(Shortfall why) => switch (why) {
    Shortfall.videos => _processor ? _l10n.processorVideosTooMuch : _l10n.videosTooMuch,
    Shortfall.level => _processor ? _l10n.processorLevelTooMuch : _l10n.levelTooMuch,
    Shortfall.late => _l10n.framesLate,
  };

  String slower(int percent) => _processor ? _l10n.processorSlower(percent) : _l10n.slowerPresets(percent);
  String faster(int percent) => _processor ? _l10n.processorFaster(percent) : _l10n.fasterPresets(percent);
  String get slowerReasons => _processor ? _l10n.processorSlowerReasons : _l10n.slowerReasons;
  String get failed => _processor ? _l10n.processorFailed : _l10n.errorDeviceFailed;

  /// Nothing here can compute. On a phone only a GPU could.
  static String none(L10n l10n) =>
      defaultTargetPlatform == TargetPlatform.android ? l10n.errorNoDevice : l10n.processorMissing;
}
