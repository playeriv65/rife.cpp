import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../state/speed_test.dart';
import 'report.dart';

/// Below the results of a speed test: whether they may be sent. Nothing once that is answered.
class SpeedQuestion extends StatefulWidget {
  final SpeedTest test;
  const SpeedQuestion(this.test, {super.key});

  @override
  State<SpeedQuestion> createState() => _SpeedQuestionState();
}

class _SpeedQuestionState extends State<SpeedQuestion> {
  bool _always = true;

  @override
  Widget build(BuildContext context) {
    final speeds = Reporting.of(context)?.speeds, test = widget.test;
    if (speeds == null) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([speeds.changes, test]),
      builder: (context, _) => !speeds.asks(test)
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(l10n.speedQuestion),
                  FilledButton.tonal(
                    onPressed: () => speeds.send(test, always: _always),
                    child: Text(l10n.send),
                  ),
                  TextButton(onPressed: speeds.refuse, child: Text(l10n.dontSend)),
                  MergeSemantics(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _always = !_always),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(value: _always, onChanged: (on) => setState(() => _always = on!)),
                          Flexible(child: Text(l10n.sendAlways)),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                  ),
                  SpeedContentButton(test),
                ],
              ),
            ),
    );
  }
}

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
          SpeedContentButton(speeds.test),
        ],
      ),
    );
  }
}

/// Opens exactly what is sent; nothing before the first test.
class SpeedContentButton extends StatelessWidget {
  final SpeedTest test;
  const SpeedContentButton(this.test, {super.key});

  @override
  Widget build(BuildContext context) {
    final content = Reporting.of(context)?.speeds?.contentOf(test);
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
