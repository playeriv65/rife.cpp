import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/action.dart';
import '../model/device.dart';
import '../ports/files.dart';
import '../ports/reports.dart';
import '../state/reporter.dart';
import 'device_texts.dart';

/// Shows what would be sent, and sends it.
class ReportSheet extends StatefulWidget {
  final Reporter reporter;
  final Files files;

  /// What is sent: this and the words of the person, nothing else.
  final Json report;
  const ReportSheet({super.key, required this.reporter, required this.files, required this.report});

  @override
  State<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<ReportSheet> {
  final _said = TextEditingController();

  /// The part that is read; null: the list.
  String? _open;
  bool _sending = false;
  String? _failure;
  String? _number;

  @override
  void dispose() {
    _said.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _failure = null;
    });
    String? number, failure;
    try {
      number = await widget.reporter.send(widget.report, _said.text);
    } on ReportException catch (e) {
      failure = e.code;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _number = number;
      _failure = failure;
    });
  }

  /// The parts of the report with their texts, as they are sent.
  Map<String, String> _parts(L10n l10n) {
    const own = {'videos', 'devices', 'benchmark', 'rates', 'settings', 'log'};
    String text(Object? value) => const JsonEncoder.withIndent('  ').convert(value);
    final report = widget.report;
    return {
      if (report['videos'] case final String videos) l10n.pageVideos: videos,
      l10n.reportLog: report['log']! as String,
      DeviceTexts(
        l10n,
        processor: (report['devices']! as List).cast<Json>().firstOrNull?['id'] == Device.processorId,
      ).label: text(
        report['devices'],
      ),
      if (report.containsKey('benchmark') || report.containsKey('rates'))
        l10n.reportTest: text({'benchmark': ?report['benchmark'], 'rates': ?report['rates']}),
      l10n.settings: text(report['settings']),
      l10n.reportVersions: text({
        for (final MapEntry(:key, :value) in report.entries)
          if (!own.contains(key)) key: value,
      }),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final parts = _parts(l10n);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _open == null ? 480 : 760, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
          child: switch ((_number, _open)) {
            (final number?, _) => _thanks(l10n, number),
            (_, final open?) => _text(l10n, open, parts[open]!),
            _ => _form(l10n, parts.keys),
          },
        ),
      ),
    );
  }

  TextStyle? get _title => Theme.of(context).textTheme.titleLarge;
  TextStyle? get _quiet {
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    return textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
  }

  Widget _form(L10n l10n, Iterable<String> parts) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.sendReport, style: _title),
        const SizedBox(height: 16),
        TextField(
          controller: _said,
          enabled: !_sending,
          maxLength: 2000,
          minLines: 1,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: l10n.whatHappened,
            border: const OutlineInputBorder(),
            counterText: '',
          ),
        ),
        const SizedBox(height: 16),
        Text([l10n.whatIsSent, if (widget.report['videos'] != null) l10n.sitesAreSent].join('\n')),
        const SizedBox(height: 4),
        for (final part in parts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(part, style: Theme.of(context).textTheme.bodyMedium),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => setState(() => _open = part),
          ),
        const SizedBox(height: 8),
        Text(l10n.whereItGoes, style: _quiet),
        if (_failure case final failure?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(switch (failure) {
              'busy' => l10n.reportBusy,
              'refused' => l10n.reportRefused,
              _ => l10n.reportNoConnection,
            }, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
            FilledButton(onPressed: _sending ? null : _send, child: Text(_sending ? l10n.sending : l10n.send)),
          ],
        ),
      ],
    ),
  );

  Widget _text(L10n l10n, String part, String text) {
    final lines = const LineSplitter().convert(text);
    return Column(
      children: [
        Row(
          spacing: 8,
          children: [
            IconButton(
              tooltip: l10n.back,
              icon: const Icon(Icons.arrow_back),
              onPressed: () => setState(() => _open = null),
            ),
            Text(part, style: _title),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: SelectionArea(
            // Only the lines that are seen: a log has thousands
            child: ListView.builder(
              itemCount: lines.length,
              itemBuilder: (context, i) => Text(lines[i], style: _quiet?.copyWith(height: 1.5)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _thanks(L10n l10n, String number) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(l10n.reportSent, style: _title),
      const SizedBox(height: 8),
      Row(
        children: [
          SelectableText(number, style: _quiet),
          IconButton(
            tooltip: l10n.copy,
            icon: const Icon(Icons.copy, size: 14),
            visualDensity: VisualDensity.compact,
            onPressed: () => Clipboard.setData(ClipboardData(text: number)),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          TextButton(onPressed: () => widget.files.browse(widget.reporter.issue(number)), child: Text(l10n.openIssue)),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(l10n.close)),
        ],
      ),
    ],
  );
}
