import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';

import '../model/device.dart';
import '../../l10n/generated/app_localizations.dart';
import '../state/catalog.dart';
import '../state/job_queue.dart';
import '../state/speed_test.dart';
import '../state/options.dart';
import 'labels.dart';
import 'report.dart';
import 'room.dart';

class QueueList extends StatelessWidget {
  final JobQueue queue;
  final Catalog catalog;
  final void Function(Job job, XFile output) onCompare;
  final void Function(XFile output) onShow;
  final void Function(Job job) onRemove;

  /// Whether results are saved from here and not files already ([PanelApp.browser]).
  final bool browser;
  final SpeedTest speedTest;

  /// Beside it.
  final double margin;
  const QueueList({
    super.key,
    required this.speedTest,
    required this.queue,
    required this.catalog,
    required this.onCompare,
    required this.onShow,
    required this.onRemove,
    required this.browser,
    required this.margin,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: queue,
    builder: (context, _) => ListView(
      shrinkWrap: true,
      children: [
        for (final job in queue.jobs) ...[const Divider(height: 1), _row(context, job)],
      ],
    ),
  );

  bool _onProcessor(Job job) => switch (job.arguments['device']) {
    null => speedTest.processor,
    final device => device == Device.processorId,
  };

  Widget _row(BuildContext context, Job job) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final quiet = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    final List<Widget> side = switch (job.state) {
      Waiting() => [Text(l10n.waiting, style: quiet)],
      Running(progress: (fraction: _, :final remaining?)) => [Text(l10n.remaining(timeText(remaining)), style: quiet)],
      Running() => const [],
      Done(:final output) => [
        TextButton(onPressed: () => onCompare(job, output), child: Text(l10n.compare)),
        TextButton(onPressed: () => onShow(output), child: Text(browser ? l10n.save : l10n.openFolder)),
      ],
      Failed(:final error) => [
        if (error.code == 'output_exists') TextButton(onPressed: () => queue.replace(job), child: Text(l10n.replace)),
        ReportButton(error.code),
      ],
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, 10, margin - aroundIcon(context), 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Buttons leave no room for the texts beside them on a phone, and other texts none for large letters
          final buttons = job.state is Done || job.state is Failed;
          final below = constraints.maxWidth < (buttons ? 400 : 240) * lettersOf(context);
          return Row(
            spacing: 8,
            children: [
              Expanded(
                child: Column(
                  spacing: 4,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(switch (job.state) {
                      Done(:final output) => output.name,
                      _ => job.input.name,
                    }, overflow: TextOverflow.ellipsis),
                    switch (job.state) {
                      Running(:final progress) => LinearProgressIndicator(value: progress?.fraction),
                      Failed(:final error) => SelectableText(
                        errorText(l10n, error, processor: _onProcessor(job)),
                        style: quiet?.copyWith(color: colorScheme.error),
                      ),
                      Waiting() => Text(_summary(l10n, job), style: quiet, overflow: TextOverflow.ellipsis),
                      Done(:final duration, :final megabytes) => Text(
                        '${timeText(duration)} · ${l10n.megabytes(shortNumber(megabytes, digits: 1))}',
                        style: quiet,
                      ),
                    },
                    if (job.notKept.isNotEmpty && job.state is! Failed)
                      Text(notKeptText(l10n, job.notKept), style: quiet?.copyWith(color: colorScheme.error)),
                    if (below && side.isNotEmpty)
                      if (buttons) inLine(Wrap(spacing: 8, children: side)) else Wrap(spacing: 8, children: side),
                  ],
                ),
              ),
              if (!below) ...side,
              IconButton(
                tooltip: job.state is Running ? l10n.cancel : l10n.remove,
                icon: const Icon(Icons.close),
                onPressed: () => onRemove(job),
              ),
            ],
          );
        },
      ),
    );
  }

  String _summary(L10n l10n, Job job) {
    final options = Options(job.action, catalog);
    return [
      for (final param in job.action.params)
        if (job.arguments[param.name] case final value? when param.name != 'device')
          valueLabel(l10n, options, param, value),
    ].join(' · ');
  }
}
