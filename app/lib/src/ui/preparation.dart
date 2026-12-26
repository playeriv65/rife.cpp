import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/smoothing.dart';
import '../state/devices.dart';
import '../state/playback.dart';
import '../state/speed_test.dart';
import '../state/tuning.dart';
import 'device_report.dart';
import 'labels.dart';

/// How far the program has prepared itself for this GPU: for each preset whether its kernels are compiled and timed, and what the GPU reaches now.
/// Or why it cannot make new frames.
class Preparation extends StatelessWidget {
  static const width = 372.0;

  final Devices devices;

  /// Frames per second that films get.
  final int fps;

  /// Whether the program tests itself. A page of the site does not, so before somebody asks there is nothing to say about the presets.
  final bool testsItself;

  /// Where the extension keeps what is chosen here for the videos of other pages; null: there is nothing to choose.
  final Playback? pages;

  /// null in a browser.
  final Tuning? tuning;

  /// To the page where the GPU can be tuned.
  final VoidCallback onSettings;
  const Preparation({
    super.key,
    required this.devices,
    required this.fps,
    required this.testsItself,
    required this.pages,
    required this.tuning,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([devices, devices.speedTest, tuning, pages]),
    builder: (context, _) {
      final l10n = L10n.of(context);
      final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
      final test = devices.speedTest;
      final trouble = _trouble(l10n, devices);
      if (trouble == null && devices.all.isEmpty) return const SizedBox.shrink();
      final soft = textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant);
      return Container(
        constraints: BoxConstraints(maxWidth: pages == null ? width : double.infinity),
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          border: Border.all(color: colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pages != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(l10n.pageVideos, style: textTheme.titleMedium),
                    Text(l10n.pageVideosAbout, style: TextStyle(color: colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
            if (trouble != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 0, 8, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    Icon(Icons.error_outline, size: 18, color: colorScheme.error),
                    Expanded(child: Text(trouble)),
                  ],
                ),
              )
            else if (testsItself || test.sizes.isNotEmpty || test.progress != null) ...[
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 4),
                child: Row(
                  spacing: 12,
                  children: [
                    Text('${SpeedTest.lines}p, ${l10n.fps('$fps')}', style: soft),
                    Expanded(
                      child: Text(
                        l10n.timeAndLimit,
                        style: soft,
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              for (final preset in Preset.values)
                if (pages case final pages?)
                  _Choice(
                    label: presetLabel(l10n, preset),
                    selected: pages.preset == preset,
                    onChosen: () => pages.preset = preset,
                    child: _Row(preset, test.stateOf(preset, fps: fps), fps: fps),
                  )
                else
                  _Row(preset, test.stateOf(preset, fps: fps), fps: fps),
              if (pages case final pages?) _ByHand(pages),
              if (test.change case final change?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 4, 8, 4),
                  child: Text(
                    change > 1
                        ? l10n.slowerNow((100 * (change - 1)).round())
                        : l10n.fasterNow((100 * (1 - change)).round()),
                  ),
                ),
              const Padding(padding: EdgeInsets.fromLTRB(0, 6, 8, 6), child: Divider(height: 1)),
            ],
            if (devices.all.isNotEmpty) _gpu(context, l10n, soft),
            if (tuning case final tuning?
                when tuning.reminds && trouble == null && test.progress == null && test.sizes.isNotEmpty)
              Row(
                children: [
                  Expanded(child: Text(l10n.tuningHint, style: soft)),
                  TextButton(onPressed: onSettings, child: Text(l10n.settings)),
                  IconButton(
                    tooltip: l10n.close,
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close),
                    onPressed: tuning.dismiss,
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );

  Widget _gpu(BuildContext context, L10n l10n, TextStyle soft) {
    final test = devices.speedTest;
    final now = test.now;
    final figures = test.timesOtherSizes
        ? l10n.otherSizes
        : [
            if (now?.readGbS case final memory?) l10n.memoryNow(rateNumber(memory)),
            if (now?.fp16Tflops case final arithmetic?) '${rateNumber(arithmetic)} TFLOPS',
            if (test.at case final at?) l10n.measuredAt(_when(context, at)),
          ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(devices.all.first.name, style: soft, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (devices.all.first.missing == null)
              test.progress == null
                  ? TextButton(
                      onPressed: () => test.again(rates: false),
                      child: Text(test.sizes.isEmpty ? l10n.measure : l10n.measureAgain),
                    )
                  : TextButton(onPressed: test.end, child: Text(l10n.stop)),
          ],
        ),
        if (figures.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 8, bottom: 4),
            child: Text(figures, style: soft),
          ),
      ],
    );
  }

  /// `14:05`, and before it the day unless that is today.
  static String _when(BuildContext context, DateTime at) {
    final texts = MaterialLocalizations.of(context);
    final time = texts.formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true);
    return DateUtils.isSameDay(at, DateTime.now()) ? time : '${texts.formatShortMonthDay(at)} $time';
  }
}

/// One of several, of which one is chosen.
class _Choice extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onChosen;
  final Widget child;
  const _Choice({required this.label, required this.selected, required this.onChosen, required this.child});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: label,
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onChosen,
        borderRadius: BorderRadius.circular(8),
        child: Row(
          spacing: 12,
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 20,
              color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// All levels of the network, behind one line as long as none of them is chosen.
class _ByHand extends StatefulWidget {
  final Playback pages;
  const _ByHand(this.pages);

  @override
  State<_ByHand> createState() => _ByHandState();
}

class _ByHandState extends State<_ByHand> {
  late bool _open = widget.pages.byHand != null;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final pages = widget.pages;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Choice(
          label: l10n.byHand,
          selected: pages.byHand != null,
          onChosen: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 5, 8, 5),
            child: Row(
              children: [
                Expanded(child: Text(l10n.byHand)),
                Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18, semanticLabel: l10n.allLevels),
              ],
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 6, 8, 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final level in pages.models.current?.levelNames ?? const <String>[])
                  ChoiceChip(
                    label: Text(levelLabel(l10n, level)),
                    selected: pages.byHand == level,
                    onSelected: (_) => pages.byHand = level,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The same in one line for the page of the player: what is not ready yet, nothing where all is.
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
      final trouble = _trouble(l10n, devices);
      final next = test.progress == null
          ? null
          : Preset.values.where((preset) => test.stateOf(preset, fps: fps).readiness != Readiness.ready).firstOrNull;
      if (trouble == null && next == null) return const SizedBox.shrink();
      final (icon, color, word) = trouble != null
          ? (Icons.error_outline, Theme.of(context).colorScheme.error, trouble)
          : _signOf(context, test.stateOf(next!, fps: fps));
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          Icon(icon, size: 18, color: color),
          if (next != null && trouble == null) Text(presetLabel(l10n, next)),
          Flexible(child: Text(word)),
        ],
      );
    },
  );
}

/// Why this device cannot make new frames, if so.
String? _trouble(L10n l10n, Devices devices) => switch (devices) {
  Devices(:final failure?) => errorText(l10n, failure),
  Devices(all: [final first, ...]) when first.missing != null => l10n.cannotRun(first.missing!),
  Devices(speedTest: SpeedTest(:final wrong?)) => errorText(l10n, wrong),
  Devices(speedTest: SpeedTest(:final failure?)) => errorText(l10n, failure),
  Devices(speedTest: SpeedTest(noModel: true)) => l10n.errorModelMissing,
  _ => null,
};

/// Red: not ready or too slow, amber: under way, green: ready; with an icon and a word for those who do not see the colour.
(IconData, Color, String) _signOf(BuildContext context, PresetState state) {
  final l10n = L10n.of(context);
  final ThemeData(:colorScheme, :brightness) = Theme.of(context);
  final dark = brightness == Brightness.dark;
  final red = colorScheme.error;
  final amber = dark ? const Color(0xFFFFC145) : const Color(0xFF8F5F00);
  final green = dark ? const Color(0xFF7FD49A) : const Color(0xFF1B7A3D);
  return switch (state) {
    PresetState(readiness: Readiness.waiting) => (Icons.radio_button_unchecked, red, l10n.notPrepared),
    PresetState(readiness: Readiness.compiling, kernels: (final done, final needed)?) => (
      Icons.timelapse,
      amber,
      l10n.compiling(done, needed),
    ),
    PresetState(readiness: Readiness.compiling || Readiness.measuring) => (Icons.timelapse, amber, l10n.measuringNow),
    PresetState(keepsUp: false) => (Icons.error_outline, red, l10n.tooSlow),
    _ => (Icons.check_circle, green, l10n.prepared),
  };
}

/// A preset: a sign and a colour, what it is on this computer, and a word for what is missing or its time.
class _Row extends StatelessWidget {
  final Preset preset;
  final PresetState state;
  final int fps;
  const _Row(this.preset, this.state, {required this.fps});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final (icon, color, word) = _signOf(context, state);
    final ready = state.readiness == Readiness.ready;
    final time = switch (state.p99Ms) {
      final ms? when ready => l10n.milliseconds(
        '${ms.toStringAsFixed(1)} / ${SpeedTest.msFor(fps).toStringAsFixed(1)}',
      ),
      _ => null,
    };
    final narrow = MediaQuery.sizeOf(context).width < 480 || !state.keepsUp; // two lines: a long word beside the time
    Widget pair(double spacing, CrossAxisAlignment side, List<Widget> children) => Flex(
      direction: narrow ? Axis.vertical : Axis.horizontal,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: narrow ? side : CrossAxisAlignment.center,
      spacing: narrow ? 0 : spacing,
      children: children,
    );
    final level = Text(
      state.level == null ? '' : levelLabel(l10n, state.level!),
      style: TextStyle(color: colorScheme.onSurfaceVariant),
      overflow: TextOverflow.ellipsis,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 5, 8, 5),
      child: TweenAnimationBuilder(
        tween: ColorTween(end: color),
        duration: const Duration(milliseconds: 400),
        builder: (context, color, _) => Row(
          spacing: 10,
          children: [
            Icon(icon, size: 18, color: color, semanticLabel: word),
            Expanded(
              child: pair(10, CrossAxisAlignment.start, [
                Text(presetLabel(l10n, preset)),
                narrow ? level : Flexible(child: level),
              ]),
            ),
            DefaultTextStyle.merge(
              style: TextStyle(
                color: ready && state.keepsUp ? colorScheme.onSurface : color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              child: pair(8, CrossAxisAlignment.end, [
                if (!ready || !state.keepsUp) Text(word),
                if (time != null) Text(time),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
