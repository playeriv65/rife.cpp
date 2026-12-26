import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/device.dart';
import '../model/smoothing.dart';
import '../state/devices.dart';
import '../state/playback.dart';
import '../state/speed_test.dart';
import 'labels.dart';
import 'level_table.dart';
import 'report.dart';
import 'room.dart';
import 'timing_sign.dart';

/// How far the program has prepared itself for a GPU: for each preset whether its kernels are compiled and timed, and its time against the limit.
/// Or why it cannot make new frames. Its height is the same from the first picture on.
class Preparation extends StatelessWidget {
  final Devices devices;

  /// null: it is not known yet, or there is none.
  final Device? device;
  final SpeedTest test;

  /// Frames per second that films get.
  final int fps;

  /// Where the extension keeps what is chosen here for the videos of other pages; null: there is nothing to choose.
  final Playback? pages;
  const Preparation({
    super.key,
    required this.devices,
    required this.device,
    required this.test,
    required this.fps,
    required this.pages,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final l10n = L10n.of(context);
      final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
      return Card.outlined(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pages != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
                child: Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(l10n.pageVideos, style: textTheme.titleMedium),
                    Text(l10n.pageVideosAbout, style: TextStyle(color: colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
            _presets(context, l10n, constraints.maxWidth),
            if (pages case final pages?) ...[
              const Divider(height: 1),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _ByHand(pages)),
            ],
          ],
        ),
      );
    },
  );

  /// What the times are, and a cell for each preset. Where the GPU cannot make new frames, why, in the same room.
  Widget _presets(BuildContext context, L10n l10n, double width) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final soft = textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant);
    final trouble = _trouble(l10n, devices, device, test);
    final chooses = pages != null;
    final roomy = 3 * _Cell.roomFor(context, l10n, chooses: chooses),
        tight = 3 * _Cell.roomFor(context, l10n, chooses: chooses, tight: true);
    final wide = width >= tight + 2; // the lines between them
    final cells = [
      for (final preset in Preset.values)
        _Cell(
          preset,
          test.stateOf(preset, fps: fps),
          fps: fps,
          running: test.progress != null,
          tight: wide && width < roomy + 2,
          selected: pages == null ? null : pages!.preset == preset,
          onChosen: () => pages!.preset = preset,
        ),
    ];
    final all = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 16,
            children: [
              Text('${SpeedTest.lines}p, ${l10n.fps('$fps')}', style: soft),
              Text(l10n.timeAndLimit, style: soft),
            ],
          ),
        ),
        if (changeText(l10n, test.change, SpeedTest.lines, fps) case final change?)
          Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: ChangeNote(test.change!, change)),
        if (wide)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, cell) in cells.indexed) ...[
                  if (i > 0) const VerticalDivider(width: 1, indent: 10, endIndent: 14),
                  Expanded(child: cell),
                ],
              ],
            ),
          )
        else
          ...cells,
      ],
    );
    if (trouble == null) return all;
    return Stack(
      alignment: Alignment.center,
      children: [
        Visibility(visible: false, maintainSize: true, maintainAnimation: true, maintainState: true, child: all),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              Icon(Icons.error_outline, size: 18, color: colorScheme.error),
              Flexible(child: Text(trouble)),
            ],
          ),
        ),
      ],
    );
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
      final trouble = _trouble(l10n, devices, devices.all.firstOrNull, test);
      final next = test.progress == null
          ? null
          : Preset.values.where((preset) => test.stateOf(preset, fps: fps).readiness != Readiness.ready).firstOrNull;
      if (trouble == null && next == null) return const SizedBox.shrink();
      final (sign, word) = trouble != null
          ? (null, trouble)
          : _signOf(l10n, test.stateOf(next!, fps: fps), running: true);
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          if (sign == null)
            Icon(Icons.error_outline, size: 18, color: Theme.of(context).colorScheme.error)
          else
            TimingSign(sign, size: 18, label: word),
          if (next != null && trouble == null) Text(presetLabel(l10n, next)),
          Flexible(child: Text(word)),
          if (trouble != null)
            ReportButton(
              (devices.failure ?? test.wrong ?? test.failure)?.code ?? (test.noModel ? 'no_model' : 'no_device'),
            ),
        ],
      );
    },
  );
}

/// Why [device] cannot make new frames, if so.
String? _trouble(L10n l10n, Devices devices, Device? device, SpeedTest test) => switch (devices.failure) {
  final failure? => errorText(l10n, failure),
  _ when device?.missing != null => l10n.cannotRun(device!.missing!),
  _ => switch (test.wrong ?? test.failure) {
    final failure? => errorText(l10n, failure),
    _ => test.noModel ? l10n.errorModelMissing : null,
  },
};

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

/// A preset: what it is on this computer, its time against the limit in numbers and as a bar, and a word for what is missing.
class _Cell extends StatelessWidget {
  final Preset preset;
  final PresetState state;
  final int fps;
  final bool running;

  /// Everything in a line of its own.
  final bool tight;

  /// null: there is nothing to choose.
  final bool? selected;
  final VoidCallback onChosen;
  const _Cell(
    this.preset,
    this.state, {
    required this.fps,
    required this.running,
    required this.tight,
    required this.selected,
    required this.onChosen,
  });

  static const _sign = 18.0 + 8, _button = 20.0 + 8;
  static double _side({required bool tight}) => tight ? 10 : 16;
  static TextStyle _small(BuildContext context) => Theme.of(context).textTheme.bodySmall!;

  /// How wide it has to be for the longest texts that can stand in it.
  static double roomFor(BuildContext context, L10n l10n, {required bool chooses, bool tight = false}) {
    final texts = Theme.of(context).textTheme;
    final name =
        _sign +
        (chooses ? _button : 0) +
        widthOf(context, [for (final preset in Preset.values) presetLabel(l10n, preset)], texts.titleSmall);
    final level = widthOf(context, [l10n.levelLines('1080', '4')]);
    final ms = widthOf(context, [l10n.milliseconds('88.8 / 88.8')], texts.bodyMedium);
    final note = widthOf(context, [l10n.compiling(88, 88), l10n.notMeasured, l10n.measuringNow], _small(context));
    final best = widthOf(context, [l10n.bestPicture('${SpeedTest.lines}p')], _small(context));
    return 2 * _side(tight: tight) +
        (tight
            ? [name, level, ms, note].reduce(math.max)
            : math.max(name + 12 + level, ms + 12 + math.max(note, best)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final ThemeData(:colorScheme, :textTheme) = theme;
    final soft = _small(context).copyWith(color: colorScheme.onSurfaceVariant);
    final (sign, word) = _signOf(l10n, state, running: running);
    final ready = state.readiness == Readiness.ready;
    final limit = SpeedTest.msFor(fps);
    final note = switch (sign) {
      Sign.yes => preset == Preset.quality && state.isBest ? l10n.bestPicture('${SpeedTest.lines}p') : '',
      _ => word,
    };
    final change = MediaQuery.disableAnimationsOf(context) ? Duration.zero : TimingSign.change;
    final label = presetLabel(l10n, preset);
    final name = [
      if (selected case final selected?)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
            size: 20,
            color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
          ),
        ),
      TimingSign(sign, size: 18, label: word),
      const SizedBox(width: 8),
      Text(label, style: textTheme.titleSmall),
    ];
    final level = Text(
      state.level == null ? '' : levelLabel(l10n, state.level!),
      style: TextStyle(color: colorScheme.onSurfaceVariant),
      textAlign: tight ? TextAlign.start : TextAlign.end,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final time = AnimatedDefaultTextStyle(
      duration: change,
      style: textTheme.bodyMedium!.copyWith(
        color: ready ? (state.keepsUp ? colorScheme.onSurface : colorScheme.error) : colorScheme.outline,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      child: Text(l10n.milliseconds('${state.p99Ms?.toStringAsFixed(1) ?? '–'} / ${limit.toStringAsFixed(1)}')),
    );
    final about = Text(
      note,
      style: sign == Sign.no ? soft.copyWith(color: colorScheme.error) : soft,
      textAlign: tight ? TextAlign.start : TextAlign.end,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final side = _side(tight: tight);
    final cell = Padding(
      padding: EdgeInsets.fromLTRB(side, 8, side, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (tight) ...[
            Row(children: name),
            level,
            time,
            about,
          ] else ...[
            Row(
              children: [
                ...name,
                const SizedBox(width: 12),
                Expanded(child: level),
              ],
            ),
            Row(
              spacing: 12,
              children: [
                time,
                Expanded(child: about),
              ],
            ),
          ],
          const SizedBox(height: 2),
          _Bar(
            share: (state.p99Ms ?? 0) / limit,
            color: switch (sign) {
              Sign.yes => goodColor(theme),
              Sign.no => colorScheme.error,
              _ => colorScheme.outline,
            },
            change: change,
          ),
        ],
      ),
    );
    if (selected == null) return cell;
    return Semantics(
      container: true,
      label: label,
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(onTap: onChosen, child: cell),
    );
  }
}

/// The share of the time that a new frame takes.
class _Bar extends StatelessWidget {
  final double share;
  final Color color;
  final Duration change;
  const _Bar({required this.share, required this.color, required this.change});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(2),
    child: Container(
      height: 4,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      alignment: Alignment.centerLeft,
      child: AnimatedFractionallySizedBox(
        duration: change,
        curve: Curves.easeOut,
        widthFactor: share.clamp(0.0, 1.0),
        heightFactor: 1,
        child: AnimatedContainer(duration: change, color: color),
      ),
    ),
  );
}
