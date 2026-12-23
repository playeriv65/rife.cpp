import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/player_status.dart';
import '../../model/smoothing.dart';
import '../../state/playback.dart';
import '../../state/speed_test.dart';
import '../labels.dart';

/// Beside the picture: how the new frames do, and the choice of their quality.
class SmoothingPanel extends StatelessWidget {
  final Playback playback;
  const SmoothingPanel({super.key, required this.playback});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final Playback(:status, :speedTest) = playback;
    final smoothing = status.smoothing;
    final busy = (smoothing?.meanMs ?? 0) / 1000 * status.newFps; // share of the time of the GPU
    return Material(
      color: colorScheme.surfaceContainerLow,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _Number(l10n.motion, status.address == null ? '–' : rateText(l10n, status)),
          const SizedBox(height: 12),
          _Number(l10n.perNewFrame, smoothing == null ? '–' : l10n.milliseconds(smoothing.meanMs.toStringAsFixed(1))),
          if (smoothing != null) ...[
            const SizedBox(height: 20),
            Text(l10n.lastMinute, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            SizedBox(
              height: 72,
              child: CustomPaint(
                painter: _Times(
                  playback.times,
                  1000 / status.fps,
                  label: l10n.milliseconds((1000 / status.fps).toStringAsFixed(1)),
                  style: textTheme.labelSmall!.copyWith(color: colorScheme.onSurfaceVariant),
                  line: colorScheme.primary,
                  grid: colorScheme.outlineVariant,
                ),
              ),
            ),
            const SizedBox(height: 16),
            _Row(l10n.missedFrames, '${(100 * (1 - status.seen / status.fps).clamp(0, 1)).round()}%'),
          ],
          if (playback.motion == Motion.failed) ...[
            const SizedBox(height: 16),
            Text(motionText(l10n, playback), style: TextStyle(color: colorScheme.error)),
            const SizedBox(height: 4),
            SelectableText(playback.notSmooth?.message ?? '', style: textTheme.bodySmall, maxLines: 6),
          ],
          if (status.suits(120)) ...[
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(child: Text(l10n.motion, style: textTheme.titleSmall)),
                SegmentedButton(
                  showSelectedIcon: false,
                  segments: [
                    for (final fps in const [60, 120]) ButtonSegment(value: fps, label: Text('$fps')),
                  ],
                  selected: {playback.fps},
                  onSelectionChanged: (chosen) => playback.fps = chosen.single,
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          Text(l10n.quality, style: textTheme.titleSmall),
          const SizedBox(height: 4),
          _choices(l10n),
          if (busy > 0.5) ...[
            const SizedBox(height: 12),
            Text(l10n.heavy((100 * busy).round().clamp(0, 100)), style: textTheme.bodySmall),
          ],
          if (speedTest.gpu case final gpu? when playback.speeds != null) ...[
            const SizedBox(height: 12),
            Text(
              speedTest.busy ? l10n.measuredBusy(gpu) : l10n.measuredOn(gpu),
              style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _choices(L10n l10n) {
    final smoothing = playback.status.smoothing;
    final Playback(:speeds) = playback;
    // A size of video with fewer speeds than names has the best ones
    final offered = Quality.values.where((quality) => speeds?.containsKey(quality) ?? true);
    final lowered = smoothing != null && smoothing.quality.index < playback.quality.index;
    return Column(
      children: [
        _Choice(
          label: l10n.automatic,
          note: qualityLabel(l10n, smoothing?.quality ?? playback.quality),
          selected: playback.chosen == null,
          onTap: () => playback.chosen = null,
        ),
        for (final quality in offered)
          _Choice(
            label: qualityLabel(l10n, quality),
            tag: quality == playback.recommended ? l10n.recommended : null,
            note: switch (speeds?[quality]) {
              null => '',
              final speed when SpeedTest.keepsUp(speed, fps: playback.fps) => l10n.milliseconds(
                speed.gpuMs.toStringAsFixed(1),
              ),
              _ => l10n.tooSlow,
            },
            selected: playback.chosen == quality,
            onTap: () => playback.chosen = quality,
          ),
        if (lowered)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(l10n.loweredTo(qualityLabel(l10n, smoothing.quality))),
            ),
          ),
      ],
    );
  }
}

class _Number extends StatelessWidget {
  final String label;
  final String value;
  const _Number(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
        Text(value, style: textTheme.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  const _Row(this.label, this.value);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
        Text(value, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
      ],
    ),
  );
}

class _Choice extends StatelessWidget {
  final String label;
  final String? tag;
  final String note;
  final bool selected;
  final VoidCallback onTap;
  const _Choice({required this.label, this.tag, required this.note, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? colors.secondaryContainer : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Text(label),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tag ?? '', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.primary)),
              ),
              Text(
                note,
                style: TextStyle(color: colors.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The times per new frame of the last minute, a value per second, below the time that a frame is shown.
class _Times extends CustomPainter {
  final List<double> times;
  final double limit;
  final String label;
  final TextStyle style;
  final Color line;
  final Color grid;
  _Times(
    List<double> times,
    this.limit, {
    required this.label,
    required this.style,
    required this.line,
    required this.grid,
  }) : times = List.of(times);

  @override
  void paint(Canvas canvas, Size size) {
    final text = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final top = 1.25 * times.fold(limit, math.max);
    double y(double ms) => size.height * (1 - ms / top);
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), Paint()..color = grid);
    for (var x = 0.0; x < size.width - text.width - 8; x += 8) {
      canvas.drawLine(Offset(x, y(limit)), Offset(x + 4, y(limit)), Paint()..color = grid);
    }
    text.paint(canvas, Offset(size.width - text.width, y(limit) - text.height / 2));
    if (times.length < 2) return;
    final step = size.width / 59;
    final start = size.width - step * (times.length - 1); // the newest at the right edge
    final path = Path()..moveTo(start, y(times.first));
    for (final (i, ms) in times.indexed.skip(1)) {
      path.lineTo(start + i * step, y(ms));
    }
    final below = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(start, size.height)
      ..close();
    canvas.drawPath(below, Paint()..color = line.withValues(alpha: 0.18));
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_Times old) => true; // built again once a second, when there is a new value
}
