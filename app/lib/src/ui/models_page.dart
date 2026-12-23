import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/network.dart';
import '../state/models.dart';
import 'labels.dart';

/// The networks that make new frames: which one the player uses, and more of them to download.
class ModelsPage extends StatefulWidget {
  final Models models;
  const ModelsPage({super.key, required this.models});

  @override
  State<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends State<ModelsPage> {
  @override
  void initState() {
    super.initState();
    widget.models.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return ListenableBuilder(
      listenable: widget.models,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (widget.models.offline)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(l10n.modelsOffline, style: muted),
            ),
          for (final model in widget.models.all) _Row(models: widget.models, model: model),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final Models models;
  final Network model;
  const _Row({required this.models, required this.model});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final muted = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    final used = model.id == models.current?.id;
    final progress = models.progress(model);
    return Card.outlined(
      color: used ? colorScheme.secondaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(model.unfinished ? l10n.unfinishedModel(model.name) : model.name, style: textTheme.titleMedium),
                if (model.recommended)
                  Text(l10n.recommended, style: textTheme.labelSmall?.copyWith(color: colorScheme.primary)),
              ],
            ),
            Text(model.description(l10n.localeName)),
            Text(
              [
                model.date,
                l10n.megabytes(model.megabytes.toStringAsFixed(0)),
                switch (model.state) {
                  _ when model.needsVersion != null => l10n.needsVersion(model.needsVersion!),
                  Availability.builtIn => l10n.builtIn,
                  Availability.installed => l10n.installed,
                  Availability.update => l10n.updateOf(model.availableDate!),
                  _ => l10n.notDownloaded,
                },
              ].join('  ·  '),
              style: muted,
            ),
            if (models.error(model) case final error?)
              Text(errorText(l10n, error), style: TextStyle(color: colorScheme.error)),
            if (progress != null)
              Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(2)),
                  ),
                  TextButton(onPressed: () => models.cancel(model), child: Text(l10n.cancel)),
                ],
              )
            else if (used || model.file != null || model.offered)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (used)
                    Text(l10n.inUse, style: textTheme.labelLarge?.copyWith(color: colorScheme.primary))
                  else if (model.file != null)
                    FilledButton.tonal(onPressed: () => models.use(model), child: Text(l10n.use)),
                  if (model.offered)
                    FilledButton.tonalIcon(
                      onPressed: () => models.download(model),
                      icon: const Icon(Icons.download),
                      label: Text(model.file == null ? l10n.download : l10n.update),
                    ),
                  if (model.removable) TextButton(onPressed: () => models.remove(model), child: Text(l10n.remove)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
