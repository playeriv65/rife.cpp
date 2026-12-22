import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../state/catalog.dart';
import '../state/job_queue.dart';
import '../state/options.dart';
import 'labels.dart';

class QueueList extends StatelessWidget {
  final JobQueue queue;
  final Catalog catalog;
  final void Function(Job job, XFile output) onCompare;
  final void Function(XFile output) onShow;
  const QueueList({
    super.key,
    required this.queue,
    required this.catalog,
    required this.onCompare,
    required this.onShow,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: queue,
    builder: (context, _) => ListView.separated(
      shrinkWrap: true,
      itemCount: queue.jobs.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) => _row(context, queue.jobs[i]),
    ),
  );

  Widget _row(BuildContext context, Job job) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final quiet = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 10, 12, 10),
      child: Row(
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
                    errorText(l10n, error),
                    style: quiet?.copyWith(color: colorScheme.error),
                  ),
                  Waiting() => Text(_summary(l10n, job), style: quiet, overflow: TextOverflow.ellipsis),
                  Done(:final duration, :final megabytes) => Text(
                    '${timeText(duration)} · ${l10n.megabytes(shortNumber(megabytes, digits: 1))}',
                    style: quiet,
                  ),
                },
              ],
            ),
          ),
          ...switch (job.state) {
            Waiting() => [Text(l10n.waiting, style: quiet)],
            Running(progress: (fraction: _, :final remaining?)) => [
              Text(l10n.remaining(timeText(remaining)), style: quiet),
            ],
            Running() => const [],
            Done(:final output) => [
              if (job.action.id != 'video.cut')
                TextButton(onPressed: () => onCompare(job, output), child: Text(l10n.compare)),
              TextButton(onPressed: () => onShow(output), child: Text(l10n.openFolder)),
            ],
            Failed(:final error) => [
              if (error.code == 'output_exists')
                TextButton(onPressed: () => queue.replace(job), child: Text(l10n.replace)),
            ],
          },
          IconButton(
            tooltip: job.state is Running ? l10n.cancel : l10n.remove,
            icon: const Icon(Icons.close),
            onPressed: () => queue.remove(job),
          ),
        ],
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
