import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../state/speed_reports.dart';
import '../state/speed_test.dart';
import 'report.dart';
import 'room.dart';

/// The switch in the settings.
class SpeedSwitch extends StatelessWidget {
  const SpeedSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final speeds = Reporting.of(context)?.speeds;
    if (speeds == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([speeds.changes, speeds.test]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            title: Text(L10n.of(context).sendSpeeds),
            value: speeds.automatic,
            onChanged: (on) => speeds.automatic = on,
            contentPadding: EdgeInsets.zero,
          ),
          inLine(SpeedContentButton(speeds, speeds.test)),
        ],
      ),
    );
  }
}

/// Opens exactly what is sent; nothing before the first test.
class SpeedContentButton extends StatelessWidget {
  final SpeedReports speeds;
  final SpeedTest test;
  const SpeedContentButton(this.speeds, this.test, {super.key});

  @override
  Widget build(BuildContext context) {
    final content = speeds.contentOf(test);
    if (content == null) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    return TextButton(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) {
          final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
          final quiet = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
          return AlertDialog(
            title: Text(l10n.speedContent),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Text(l10n.speedIsSent),
                    Text(l10n.whereItGoes, style: quiet),
                    SelectableText(const JsonEncoder.withIndent('  ').convert(content), style: quiet),
                  ],
                ),
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.close))],
          );
        },
      ),
      child: Text(l10n.speedContent),
    );
  }
}
