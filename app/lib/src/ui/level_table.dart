import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/smoothing.dart';
import '../state/speed_test.dart';
import 'labels.dart';
import 'timing_sign.dart';

/// How fast every level is at every size of video: a line for each level, the fastest first, and a group of columns for each size. It is complete from the
/// start, and its columns are as wide as what will stand in them. Where the window is too narrow it shows one size at a time.
class LevelTable extends StatefulWidget {
  /// What all groups beside each other need, in letters of the normal size.
  static const width = 900.0;

  final SpeedTest test;
  const LevelTable(this.test, {super.key});

  @override
  State<LevelTable> createState() => _LevelTableState();
}

class _LevelTableState extends State<LevelTable> {
  int? _chosen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final test = widget.test;
      final all = test.levelSizes;
      final wide = constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(LevelTable.width);
      final chosen = all.contains(_chosen) ? _chosen! : all.first;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (!wide)
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [for (final lines in all) ButtonSegment(value: lines, label: Text(sizeLabel(lines)))],
              selected: {chosen},
              onSelectionChanged: (chosen) => setState(() => _chosen = chosen.single),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Names(test, lines: wide ? null : chosen),
              if (wide)
                for (final lines in all) _Group(key: ValueKey(lines), test: test, lines: lines, named: true)
              else
                // Even narrower than a phone: the names stay where they are
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: _Group(key: ValueKey(chosen), test: test, lines: chosen, named: false),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}

/// The height of a line, which grows with the letters. Where there is only one size the presets have a second line below the level.
double _height(BuildContext context, {bool twoLines = false}) =>
    MediaQuery.textScalerOf(context).scale(twoLines ? 40 : 28);

BoxDecoration _line(BuildContext context, {Color? color}) => BoxDecoration(
  color: color,
  border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 0.5)),
);

TextStyle _head(BuildContext context) {
  final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
  return textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant);
}

class _Names extends StatelessWidget {
  final SpeedTest test;

  /// The only size that is shown, whose presets stand here; null: all sizes are.
  final int? lines;
  const _Names(this.test, {required this.lines});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    Widget cell(Widget child, {BoxDecoration? decoration, bool twoLines = false}) => Container(
      height: _height(context, twoLines: twoLines),
      decoration: decoration,
      padding: const EdgeInsets.only(left: 8, right: 16),
      alignment: Alignment.centerLeft,
      child: child,
    );
    return IntrinsicWidth(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (lines == null) SizedBox(height: _height(context)),
          cell(Text(l10n.level, style: _head(context))),
          for (final level in test.levelNames)
            if (lines == null)
              cell(ExcludeSemantics(child: Text(levelLabel(l10n, level))), decoration: _line(context))
            else
              _named(context, l10n, cell, level, test.presetsAt(lines!, level)),
        ],
      ),
    );
  }

  Widget _named(
    BuildContext context,
    L10n l10n,
    Widget Function(Widget child, {BoxDecoration? decoration, bool twoLines}) cell,
    String level,
    List<Preset> presets,
  ) {
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    return cell(
      twoLines: true,
      decoration: _line(context, color: _tint(colorScheme, presets)),
      ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(levelLabel(l10n, level)),
            if (presets.isNotEmpty)
              Text(
                presetsText(l10n, presets),
                style: textTheme.labelSmall?.copyWith(color: colorScheme.primary, height: 1.2),
              ),
          ],
        ),
      ),
    );
  }
}

const _rates = [60, 120];

/// The columns of one size of video.
class _Group extends StatelessWidget {
  final SpeedTest test;
  final int lines;

  /// Whether its size stands above it.
  final bool named;
  const _Group({super.key, required this.test, required this.lines, required this.named});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final textTheme = Theme.of(context).textTheme;
    final head = _head(context);
    final common = {for (final fps in _rates) fps: test.agreedAt(lines, fps)};
    // One sign for the size, if there is a place for it
    final whole = named && common.values.toSet().length == 1 ? common.values.first : null;
    String agreed(bool keepsUp, String fps) => keepsUp ? l10n.levelsKeepUp(fps) : l10n.levelsTooSlow(fps);
    return IntrinsicWidth(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (named)
            Container(
              height: _height(context),
              padding: const EdgeInsets.only(left: 16),
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Text(sizeLabel(lines), style: textTheme.titleSmall),
                  CommonSign(whole, label: (keepsUp) => agreed(keepsUp, _rates.join(' / '))),
                  Folded(
                    open: whole != null,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ExcludeSemantics(
                        child: Text(
                          _rates.join(' / '),
                          style: head.copyWith(color: Theme.of(context).colorScheme.outline),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                children: [
                  Container(
                    height: _height(context),
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    alignment: Alignment.centerRight,
                    child: Tooltip(
                      message: l10n.p99About,
                      child: Text(l10n.p99Ms, style: head),
                    ),
                  ),
                  for (final fps in _rates)
                    Folded(
                      open: whole == null,
                      child: Container(
                        height: _height(context),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Tooltip(
                              message: l10n.rateAbout('$fps'),
                              child: Text('$fps', style: head),
                            ),
                            CommonSign(common[fps], label: (keepsUp) => agreed(keepsUp, '$fps')),
                          ],
                        ),
                      ),
                    ),
                  // As wide as the longest label that can stand below
                  if (named)
                    Opacity(
                      opacity: 0,
                      child: ExcludeSemantics(child: _Tag(presetsText(l10n, const [Preset.balanced, Preset.quality]))),
                    ),
                ],
              ),
              for (final level in test.levelNames) _row(context, l10n, level, common),
            ],
          ),
        ],
      ),
    );
  }

  TableRow _row(BuildContext context, L10n l10n, String level, Map<int, bool?> common) {
    final colors = Theme.of(context).colorScheme;
    final state = test.levelState(lines, level);
    final presets = state == null ? const <Preset>[] : test.presetsAt(lines, level);
    final done = state?.timing == Timing.done;
    final speed = state?.speed;
    final ms = speed?.p99Ms.toStringAsFixed(1);
    Sign signOf(int fps) => switch (state!) {
      LevelState(timing: Timing.waiting) => Sign.waiting,
      LevelState(timing: Timing.running) => Sign.running,
      LevelState(:final keepsUp) => switch (keepsUp[fps]) {
        true => Sign.yes,
        false => Sign.no,
        null => Sign.unknown,
      },
    };
    String word(Sign sign) => switch (sign) {
      Sign.waiting => l10n.waiting,
      Sign.running => l10n.measuringNow,
      Sign.yes => l10n.yes,
      Sign.no => l10n.no,
      Sign.unknown => l10n.unknown,
    };
    final about = switch (state) {
      LevelState(timing: Timing.done, speed: final speed?) => l10n.levelTimes(
        speed.meanMs.toStringAsFixed(1),
        speed.newFps.round(),
      ),
      LevelState(timing: Timing.done, :final keepsUp) =>
        keepsUp.values.every((known) => known == null) ? l10n.levelUnknown : l10n.levelFollows,
      LevelState(timing: Timing.waiting) => l10n.waiting,
      LevelState(timing: Timing.running) => l10n.measuringNow,
      LevelState(timing: Timing.none) => l10n.notMeasured,
      null => null,
    };
    // One thing for a screen reader, said by its first cell
    final spoken = state == null
        ? null
        : [
            '${levelLabel(l10n, level)}, ${sizeLabel(lines)}',
            if (ms != null) l10n.milliseconds(ms),
            for (final fps in _rates) '$fps: ${word(signOf(fps))}',
            if (presets.isNotEmpty) presetsText(l10n, presets),
          ].join(', ');
    Widget cell(Widget? child, {bool number = false}) {
      final box = Container(
        height: _height(context, twoLines: !named),
        padding: EdgeInsets.only(left: number ? 16 : 8, right: 8),
        alignment: number ? Alignment.centerRight : Alignment.center,
        child: child,
      );
      final told = Semantics(label: number ? spoken : null, excludeSemantics: true, container: number, child: box);
      return about == null ? told : Tooltip(message: about, excludeFromSemantics: true, child: told);
    }

    Widget? sign(int fps) =>
        state == null ? null : TimingSign(signOf(fps), size: 16, pale: done && speed == null, label: word(signOf(fps)));
    return TableRow(
      decoration: _line(context, color: _tint(colors, presets)),
      children: [
        cell(
          number: true,
          ms == null
              ? null
              : AnimatedDefaultTextStyle(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : TimingSign.change,
                  style: DefaultTextStyle.of(context).style.copyWith(
                    color: done ? colors.onSurface : colors.outline,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  child: Text(ms),
                ),
        ),
        for (final fps in _rates) Folded(open: common[fps] == null, child: cell(sign(fps))),
        if (named)
          presets.isEmpty ? const SizedBox.shrink() : ExcludeSemantics(child: _Tag(presetsText(l10n, presets))),
      ],
    );
  }
}

/// Behind the levels that are presets.
Color? _tint(ColorScheme colors, List<Preset> presets) =>
    presets.isEmpty ? null : colors.secondaryContainer.withValues(alpha: 0.5);

/// Which presets a level is.
class _Tag extends StatelessWidget {
  final String text;
  const _Tag(this.text);

  @override
  Widget build(BuildContext context) {
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 12),
      child: Text(text, softWrap: false, style: textTheme.labelSmall?.copyWith(color: colorScheme.primary)),
    );
  }
}
