import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/smoothing.dart';
import '../state/speed_test.dart';
import 'labels.dart';
import 'room.dart';
import 'timing_sign.dart';

/// How fast every level is at every size of video: a line for each level, the fastest first, and a group of columns for each size. It is complete from the
/// start, and fills the width that it has. Where that is little the presets stand below the times instead of beside them, and only where the groups do not even
/// fit in this way it shows one size at a time.
class LevelTable extends StatefulWidget {
  final SpeedTest test;

  /// Frames per second for which the presets stand in it.
  final int fps;
  const LevelTable(this.test, {super.key, required this.fps});

  /// What it needs with the presets beside the times.
  static double roomFor(BuildContext context, SpeedTest test) => _Widths.of(context, test, beside: true).all;

  @override
  State<LevelTable> createState() => _LevelTableState();
}

/// How wide the columns have to be, by the longest texts that can stand in them.
class _Widths {
  final int groups;

  /// Before every group and behind the last one.
  final double gap;
  final double names, number, sign;

  /// Of the presets: beside the times, else below them.
  final double tags;
  final bool beside;
  const _Widths(this.groups, this.gap, this.names, this.number, this.sign, this.tags, {required this.beside});

  factory _Widths.of(BuildContext context, SpeedTest test, {required bool beside}) {
    final l10n = L10n.of(context);
    final head = _head(context);
    final tags = [
      for (final pair in const [
        [Preset.smooth, Preset.balanced],
        [Preset.balanced, Preset.quality],
      ])
        [
          for (final preset in pair) widthOf(context, [presetLabel(l10n, preset)], _Tags.style(context)) + _Tags.around,
        ].reduce((a, b) => a + b),
      widthOf(context, [l10n.allPresets], _Tags.style(context)) + _Tags.around,
    ].reduce(math.max);
    return _Widths(
      test.levelSizes.length,
      beside ? 16 : 8,
      math.max(
        widthOf(context, [for (final level in test.levelNames) levelLabel(l10n, level)]),
        widthOf(context, [l10n.level], head),
      ),
      math.max(widthOf(context, ['88.8']), widthOf(context, [l10n.p99Ms], head)),
      widthOf(context, [for (final fps in _rates) '$fps'], head) + Verdict.around + (beside ? 8 : 0),
      tags,
      beside: beside,
    );
  }

  double get times => gap + number + sign * _rates.length;
  double get group => beside ? times + tags : math.max(times, gap + tags);
  double get all => gap + names + groups * group + gap;
}

class _LevelTableState extends State<LevelTable> {
  int? _chosen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final l10n = L10n.of(context);
      final test = widget.test;
      final sizes = test.levelSizes;
      final roomy = _Widths.of(context, test, beside: true), tight = _Widths.of(context, test, beside: false);
      final widths = constraints.maxWidth >= roomy.all ? roomy : tight;
      final wide = constraints.maxWidth >= tight.all;
      final chosen = sizes.contains(_chosen) ? _chosen! : sizes.first;
      final shown = wide ? sizes : [chosen];
      final width = math.max(constraints.maxWidth, widths.gap * 2 + widths.names + (wide ? 0 : widths.times));
      final spare = width - (wide ? widths.all : widths.gap * 2 + widths.names + widths.times);
      // Every column gets its part of what is left, so that the lines end where the page does
      final names = widths.gap + widths.names * (1 + spare / (width - spare));
      final group = (width - widths.gap - names) / shown.length;
      final table = SizedBox(
        width: width,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: names,
              child: _Names(test, widths, fps: widget.fps, lines: wide ? null : chosen),
            ),
            for (final (i, lines) in shown.indexed)
              SizedBox(
                key: ValueKey(lines),
                width: group + (i == shown.length - 1 ? widths.gap : 0),
                child: _Group(
                  test: test,
                  fps: widget.fps,
                  lines: lines,
                  widths: widths,
                  tagged: wide,
                  end: i == shown.length - 1 ? widths.gap : 0,
                ),
              ),
          ],
        ),
      );
      final soft = Theme.of(context).textTheme.bodySmall!
          .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(l10n.tableAbout('${widget.fps}'), style: soft),
          if (!wide)
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [for (final lines in sizes) ButtonSegment(value: lines, label: Text(sizeLabel(lines)))],
                selected: {chosen},
                onSelectionChanged: (chosen) => setState(() => _chosen = chosen.single),
              ),
            ),
          // Only large letters on a phone need more than there is
          if (width > constraints.maxWidth)
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: table)
          else
            table,
        ],
      );
    },
  );
}

/// The height of a line, which grows with the letters. Where the presets stand below something there are two.
double _height(BuildContext context, {bool twoLines = false}) =>
    MediaQuery.textScalerOf(context).scale(twoLines ? 42 : 28);

BoxDecoration _line(BuildContext context) => BoxDecoration(
  border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 0.5)),
);

TextStyle _head(BuildContext context) {
  final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
  return textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant);
}

class _Names extends StatelessWidget {
  final SpeedTest test;
  final _Widths widths;
  final int fps;

  /// The only size that is shown, whose presets stand here; null: all sizes are.
  final int? lines;
  const _Names(this.test, this.widths, {required this.fps, required this.lines});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    Widget cell(Widget child, {BoxDecoration? decoration, bool twoLines = false}) => Container(
      height: _height(context, twoLines: twoLines),
      decoration: decoration,
      padding: EdgeInsets.only(left: widths.gap),
      alignment: Alignment.centerLeft,
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lines == null) SizedBox(height: _height(context)),
        cell(Text(l10n.level, style: _head(context))),
        for (final level in _levelsOf(test, lines))
          if (lines == null)
            cell(
              ExcludeSemantics(child: Text(levelLabel(l10n, level), maxLines: 1)),
              decoration: _line(context),
              twoLines: !widths.beside,
            )
          else
            _named(context, l10n, cell, level, test.presetsAt(lines!, level, fps: fps)),
      ],
    );
  }

  Widget _named(
    BuildContext context,
    L10n l10n,
    Widget Function(Widget child, {BoxDecoration? decoration, bool twoLines}) cell,
    String level,
    List<Preset> presets,
  ) => cell(
    twoLines: true,
    decoration: _line(context),
    ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(levelLabel(l10n, level), maxLines: 1), if (presets.isNotEmpty) _Tags(presets)],
      ),
    ),
  );
}

const _rates = [60, 120];

/// The levels that have a line: of the only size that is shown its own, else those of all sizes.
Iterable<String> _levelsOf(SpeedTest test, int? lines) =>
    test.levelNames.where((level) => lines == null || test.levelState(lines, level) != null);

/// The columns of one size of video.
class _Group extends StatelessWidget {
  final SpeedTest test;
  final int fps;
  final int lines;
  final _Widths widths;

  /// Whether its presets stand here.
  final bool tagged;

  /// Room behind it.
  final double end;
  const _Group({
    required this.test,
    required this.fps,
    required this.lines,
    required this.widths,
    required this.tagged,
    required this.end,
  });

  bool get _beside => tagged && widths.beside;

  /// The columns of a line. The number and the presets take what the signs leave, each its part.
  Widget _columns({required Widget number, required Widget Function(int fps) sign, Widget? tags}) => Row(
    children: [
      Expanded(flex: (10 * (widths.gap + widths.number)).round(), child: number),
      for (final fps in _rates) SizedBox(width: widths.sign, child: sign(fps)),
      if (_beside) Expanded(flex: (10 * widths.tags).round(), child: tags ?? const SizedBox.shrink()),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final textTheme = Theme.of(context).textTheme;
    final head = _head(context);
    final common = {for (final fps in _rates) fps: test.agreedAt(lines, fps)};
    // One sign for the size, or else one for a rate; the only size has its name in the button above
    final whole = tagged && common.values.toSet().length == 1 ? common.values.first : null;
    String agreed(bool keepsUp, String fps) => keepsUp ? l10n.levelsKeepUp(fps) : l10n.levelsTooSlow(fps);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tagged)
          Container(
            height: _height(context),
            // The name stands where the columns begin, and what is around it before them
            padding: EdgeInsets.only(left: widths.gap - Verdict.side),
            alignment: Alignment.centerLeft,
            child: Verdict(
              sizeLabel(lines),
              whole,
              style: textTheme.titleSmall!,
              label: (keepsUp) => agreed(keepsUp, _rates.join(' / ')),
            ),
          ),
        Container(
          height: _height(context),
          padding: EdgeInsets.only(right: end),
          child: _columns(
            number: Align(
              alignment: Alignment.centerRight,
              child: Tooltip(
                message: l10n.p99About,
                child: Text(l10n.p99Ms, style: head, maxLines: 1),
              ),
            ),
            sign: (fps) => Center(
              child: Tooltip(
                message: l10n.rateAbout('$fps'),
                child: Verdict(
                  '$fps',
                  whole == null ? common[fps] : null,
                  style: head,
                  label: (keepsUp) => agreed(keepsUp, '$fps'),
                ),
              ),
            ),
          ),
        ),
        for (final level in _levelsOf(test, tagged ? null : lines)) _row(context, l10n, level, common),
      ],
    );
  }

  Widget _row(BuildContext context, L10n l10n, String level, Map<int, bool?> common) {
    final colors = Theme.of(context).colorScheme;
    final state = test.levelState(lines, level);
    final presets = state == null ? const <Preset>[] : test.presetsAt(lines, level, fps: fps);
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
    Widget told(Widget child, String? about) =>
        about == null ? child : Tooltip(message: about, excludeFromSemantics: true, child: child);
    final times = _columns(
      number: told(
        Semantics(
          label: spoken,
          excludeSemantics: true,
          container: state != null,
          child: Align(
            alignment: Alignment.centerRight,
            child: AnimatedDefaultTextStyle(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : TimingSign.change,
              style: DefaultTextStyle.of(context).style.copyWith(
                color: done && ms != null ? colors.onSurface : colors.outline,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              child: Text(ms ?? '–', maxLines: 1),
            ),
          ),
        ),
        state == null || done && ms == null ? l10n.levelEmpty : about,
      ),
      sign: (fps) => state == null
          ? const SizedBox.shrink()
          : told(
              ExcludeSemantics(
                child: Center(
                  child: Folded(
                    open: common[fps] == null,
                    child: TimingSign(signOf(fps), size: 16, pale: done && speed == null, label: word(signOf(fps))),
                  ),
                ),
              ),
              about,
            ),
      tags: presets.isEmpty
          ? null
          : ExcludeSemantics(
              child: Align(alignment: Alignment.centerLeft, child: _Tags(presets)),
            ),
    );
    return Container(
      height: _height(context, twoLines: !_beside),
      padding: EdgeInsets.only(right: end),
      decoration: _line(context),
      child: _beside || !tagged
          ? times
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                times,
                if (presets.isNotEmpty)
                  ExcludeSemantics(
                    child: Padding(
                      padding: EdgeInsets.only(left: widths.gap),
                      child: Align(alignment: Alignment.centerLeft, child: _Tags(presets)),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Which presets a level is, each a small label.
class _Tags extends StatelessWidget {
  /// Beside the letters of a label, with the gap to the next one.
  static const around = 14.0;

  final List<Preset> presets;
  const _Tags(this.presets);

  static TextStyle style(BuildContext context) {
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    return textTheme.labelSmall!.copyWith(color: colorScheme.onPrimary, height: 1.2);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        for (final text
            in presets.length == Preset.values.length
                ? [l10n.allPresets]
                : [for (final preset in presets) presetLabel(l10n, preset)])
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(text, softWrap: false, style: style(context)),
          ),
      ],
    );
  }
}
