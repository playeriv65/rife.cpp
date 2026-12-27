import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/player_status.dart';
import '../../state/demo_comparison.dart';
import '../labels.dart';
import '../report.dart';
import 'parts.dart';

/// While a comparison is computed, and why that failed.
class ComparingPage extends StatelessWidget {
  final DemoComparison comparison;
  const ComparingPage({super.key, required this.comparison});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    final DemoComparison(:wanted, :progress, :error) = comparison;
    final remaining = progress?.remaining;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            spacing: 16,
            children: [
              Text(l10n.halves, style: textTheme.headlineSmall),
              if (wanted != null)
                Text(
                  '${l10n.smooth} ${levelLabel(l10n, wanted.level)}  |  ${rightLabel(l10n, wanted.right)}',
                  textAlign: TextAlign.center,
                ),
              if (error != null) ...[
                SelectableText(errorText(l10n, error), textAlign: TextAlign.center),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton(onPressed: comparison.show, child: Text(l10n.tryAgain)),
                    OutlinedButton(onPressed: comparison.cancel, child: Text(l10n.close)),
                    ReportButton(error.code),
                  ],
                ),
              ] else ...[
                LinearProgressIndicator(value: progress?.fraction, borderRadius: BorderRadius.circular(2)),
                Text(
                  remaining == null ? l10n.preparing : l10n.remaining(timeText(remaining)),
                  style: const TextStyle(fontFeatures: Look.figures),
                ),
                Text(
                  comparison.tooSlow ? l10n.halvesWait : l10n.halvesStay,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
                OutlinedButton(onPressed: comparison.cancel, child: Text(l10n.cancel)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// What the halves of the picture are, beside the line between them and below the bar with the title.
class HalfNames extends StatelessWidget {
  final Halves halves;
  const HalfNames({super.key, required this.halves});

  /// Where its upper edge is in a view of [size].
  static double topIn(Size size, PlayerStatus status) {
    final high = status.width == 0 ? size.height : size.width * status.height / status.width;
    final black = status.media.fills ? 0.0 : (size.height - high) / 2;
    return math.max(black + 14, 68);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    Widget name(String name, String? below, Alignment to) => Expanded(
      child: Align(
        alignment: to,
        child: DecoratedBox(
          decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text.rich(
              TextSpan(
                text: name,
                children: [
                  if (below != null)
                    TextSpan(
                      text: '\n$below',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                ],
              ),
              textAlign: to == Alignment.topRight ? TextAlign.right : TextAlign.left,
              style: const TextStyle(
                color: Look.text,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.35,
                fontFeatures: Look.figures,
              ),
            ),
          ),
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 20,
      children: [
        name(l10n.smooth, levelLabel(l10n, halves.level), Alignment.topRight),
        name(rightLabel(l10n, halves.right), null, Alignment.topLeft),
      ],
    );
  }
}
