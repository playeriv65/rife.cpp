import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/player_status.dart';
import '../../state/playback.dart';
import '../labels.dart';
import '../room.dart';
import 'parts.dart';

/// How the new frames do, to be read at a glance: the frame rates, the time of a new frame against the time that there is, and what came too
/// late.
class Performance extends StatelessWidget {
  final Playback playback;
  const Performance({super.key, required this.playback});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final PlayerStatus(
      :smoothing,
      :sourceFps,
      :allowedMs,
      :seen,
      :fps,
      :media,
      :width,
      :height,
      :shown,
      :lateBecause,
      :behind,
    ) = playback.status;
    final made = smoothing != null;
    final known =
        media.codec != null; // a browser does not tell how it decodes, and counts frames as dropped that lie under ours
    final lost = shown == null ? 0 : math.max(0, (fps - seen).round());
    return Container(
      width: 268 * lettersOf(context),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: Look.card,
        borderRadius: BorderRadius.circular(Look.radius),
        border: Border.all(color: Look.edge),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Look.text, fontSize: 13, fontFeatures: Look.figures),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              spacing: 8,
              children: [
                Text(_rate(sourceFps), style: _large(made ? Look.soft : Look.text)),
                if (made) ...[
                  Text('→', style: _large(Look.soft)),
                  Text(seen < 0.95 * fps ? '${seen.round()}' : _rate(fps), style: _large(Look.accent)),
                ],
                Text(l10n.framesPerSecond, style: const TextStyle(color: Look.soft)),
              ],
            ),
            if (smoothing != null && allowedMs != null) ...[
              const SizedBox(height: 12),
              _Row(
                l10n.perNewFrame,
                l10n.ofMilliseconds(smoothing.meanMs.toStringAsFixed(1), allowedMs.toStringAsFixed(1)),
              ),
              const SizedBox(height: 6),
              _Share(smoothing.meanMs / allowedMs),
              const SizedBox(height: 12),
              SizedBox(
                height: 44,
                width: double.infinity,
                child: CustomPaint(painter: _Times(playback.times, allowedMs)),
              ),
              const SizedBox(height: 10),
              _Row(l10n.newFrames, l10n.perSecond('${status(playback).newFps.round()}')),
              _Row(l10n.level, levelLabel(l10n, smoothing.level)),
              _Row(l10n.missedFrames, l10n.perSecond('$lost'), warns: lost > 0),
              if (lateBecause case (:final page, :final gpu))
                _Row(l10n.lateBecause, l10n.perSecond('${page.round()} / ${gpu.round()}')),
              if (behind case (:final ms, :final ownThread))
                _Row(
                  l10n.behindFilm,
                  '${l10n.milliseconds('${ms.round()}')} · ${ownThread ? l10n.ownThread : l10n.pageThread}',
                ),
            ] else ...[
              const SizedBox(height: 6),
              Text(motionText(l10n, playback), style: const TextStyle(color: Look.soft)),
              const SizedBox(height: 8),
            ],
            if (known) _Row(l10n.droppedFrames, '${media.dropped}', warns: media.dropped > 0),
            if (width > 0) _Row(l10n.video, ['$width × $height', ?media.codec?.toUpperCase()].join('  ')),
            if (known) _Row(l10n.decoder, media.decoder == null ? l10n.cpuKindShort : l10n.gpu),
          ],
        ),
      ),
    );
  }

  static PlayerStatus status(Playback playback) => playback.status;
  static String _rate(double fps) => shortNumber(fps, digits: (fps - fps.round()).abs() < 0.02 ? 0 : 2);
  static TextStyle _large(Color color) => TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: color);
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  final bool warns;
  const _Row(this.label, this.value, {this.warns = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: Look.soft)),
        ),
        Text(value, style: TextStyle(color: warns ? const Color(0xFFFFC145) : null)),
      ],
    ),
  );
}

/// Green-blue as long as there is room, yellow when there is little.
Color _colorOf(double share) => share > 0.9 ? const Color(0xFFFFC145) : Look.accent;

class _Share extends StatelessWidget {
  final double share;
  const _Share(this.share);

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(3),
    child: ColoredBox(
      color: Look.raised,
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: share.clamp(0, 1),
        child: SizedBox(height: 6, child: ColoredBox(color: _colorOf(share))),
      ),
    ),
  );
}

/// The time per new frame in each second of the last minute, the newest at the right; the upper edge is the time that there is.
class _Times extends CustomPainter {
  final List<double> times;
  final double limit;
  _Times(List<double> times, this.limit) : times = List.of(times);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = const Color(0x33FFFFFF);
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), grid);
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, 0.5), Offset(x + 4, 0.5), grid);
    }
    final step = size.width / 60;
    for (final (i, ms) in times.indexed) {
      final share = ms / limit;
      final height = math.max(1.5, size.height * share.clamp(0, 1));
      final left = size.width - step * (times.length - i);
      canvas.drawRRect(
        RRect.fromLTRBR(left + 0.5, size.height - height, left + step - 0.5, size.height, const Radius.circular(1)),
        Paint()..color = _colorOf(share),
      );
    }
  }

  @override
  bool shouldRepaint(_Times old) => true; // built again once a second, when there is a new value
}
