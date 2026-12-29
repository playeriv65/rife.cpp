import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../state/devices.dart';
import '../state/speed_test.dart';
import 'device_texts.dart';
import 'labels.dart';
import 'report.dart';
import 'timing_sign.dart';

/// What there is to say of a GPU beside its times, in a line above them: why it cannot make new frames, that it has another speed than before, or how many
/// kernels are compiled. The line keeps its place while there is nothing.
class PreparationNote extends StatelessWidget {
  final Devices devices;

  /// null: it is not known yet, or there is none.
  final Device? device;
  final SpeedTest test;

  /// Frames per second that films get.
  final int fps;

  /// Whether there is room for a line while it has nothing to say, so that the page does not move when it does.
  final bool keepsRoom;
  const PreparationNote({
    super.key,
    required this.devices,
    required this.device,
    required this.test,
    required this.fps,
    required this.keepsRoom,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final trouble = troubleOf(l10n, devices, device, test);
    final change = changeText(l10n, test, fps);
    final kernels = Preset.values.map((preset) => test.stateOf(preset, fps: fps).kernels).nonNulls.firstOrNull;
    final (icon, text) = switch ((trouble, change, kernels)) {
      (final trouble?, _, _) => (Icon(Icons.error_outline, size: 16, color: colorScheme.error), trouble.text),
      (_, final change?, _) => (Icon(Icons.info_outline, size: 16, color: colorScheme.primary), change),
      (_, _, (final done, final needed)) => (null, l10n.compiling(done, needed)),
      _ => (null, null),
    };
    Widget? line;
    if (text != null) {
      line = Row(
        spacing: 6,
        children: [
          ?icon,
          Expanded(child: Text(text, style: textTheme.bodySmall)),
        ],
      );
      if (trouble == null && change != null && test.change!.slowdown > 1) {
        line = Tooltip(
          message: DeviceTexts(l10n, processor: test.processor).slowerReasons,
          child: line,
        );
      }
    }
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: keepsRoom ? MediaQuery.textScalerOf(context).scale(20) : 0),
      child: line,
    );
  }
}

/// How far the presets are, in one line for the page of the player: what is not ready yet, nothing where all is.
class PreparationLine extends StatelessWidget {
  final Devices devices;
  final int fps;
  const PreparationLine({super.key, required this.devices, required this.fps});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([devices, devices.speedTest]),
    builder: (context, _) {
      final l10n = L10n.of(context);
      final test = devices.speedTest;
      final trouble = troubleOf(l10n, devices, devices.used, test);
      final next = test.progress == null
          ? null
          : Preset.values.where((preset) => test.stateOf(preset, fps: fps).readiness != Readiness.ready).firstOrNull;
      if (trouble == null && next == null) return const SizedBox.shrink();
      if (trouble != null) {
        return Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Icon(Icons.error_outline, size: 18, color: Theme.of(context).colorScheme.error),
                Flexible(child: Text(trouble.text)),
              ],
            ),
            ReportButton(trouble.code),
          ],
        );
      }
      final (sign, word) = _signOf(l10n, test.stateOf(next!, fps: fps), running: true);
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          TimingSign(sign, size: 18, label: word),
          Text(presetLabel(l10n, next)),
          Flexible(child: Text(word)),
        ],
      );
    },
  );
}

/// How far a preset is, as a sign and in a word. [running]: a test is under way.
(Sign, String) _signOf(L10n l10n, PresetState state, {required bool running}) => switch (state) {
  PresetState(readiness: Readiness.waiting) when !running && state.p99Ms == null => (Sign.unknown, l10n.notMeasured),
  PresetState(readiness: Readiness.waiting) => (Sign.waiting, l10n.waiting),
  PresetState(readiness: Readiness.compiling, kernels: (final done, final needed)?) => (
    Sign.running,
    l10n.compiling(done, needed),
  ),
  PresetState(readiness: Readiness.compiling || Readiness.measuring) => (Sign.running, l10n.measuringNow),
  PresetState(keepsUp: false) => (Sign.no, l10n.tooSlow),
  _ => (Sign.yes, l10n.prepared),
};
