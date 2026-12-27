import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/network.dart';
import '../state/models.dart';
import '../state/preferences.dart';
import '../state/tuning.dart';
import 'about.dart';
import 'home_page.dart';
import 'labels.dart';
import 'report.dart';
import 'speed_question.dart';

/// The language, and the networks that make new frames: which one the player uses, and more of them to download.
class SettingsPage extends StatefulWidget {
  final Models models;
  final Preferences preferences;

  /// null in a browser.
  final Tuning? tuning;

  /// Whether the demo film is there.
  final bool demo;

  /// See [PanelApp.browser].
  final bool browser;

  /// See [PanelApp.onEverywhere].
  final ValueChanged<bool>? onEverywhere;
  const SettingsPage({
    super.key,
    required this.models,
    required this.preferences,
    required this.tuning,
    required this.demo,
    required this.browser,
    required this.onEverywhere,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _languages = {'en': 'English', 'zh': '中文'};

  @override
  void initState() {
    super.initState();
    widget.models.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final titles = Theme.of(context).textTheme.titleMedium;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.models, widget.preferences]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(l10n.language, style: titles),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final MapEntry(key: code, value: name) in _languages.entries)
                ChoiceChip(
                  label: Text(name),
                  selected: code == l10n.localeName,
                  onSelected: (_) => widget.preferences.chosenLanguage = code,
                ),
            ],
          ),
          const SizedBox(height: 28),
          Text(l10n.openWith, style: titles),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final section in Section.starts)
                ChoiceChip(
                  label: Text(section.label(l10n, extension: false)),
                  selected: section == Section.startOf(widget.preferences),
                  onSelected: (_) => widget.preferences[Section.startKey] = section.name,
                ),
            ],
          ),
          // Not below the models, where nobody on a phone would look
          ReportButton(
            'settings',
            builder: (open, label) => Padding(
              padding: const EdgeInsets.only(top: 28),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: open,
                  icon: const Icon(Icons.outgoing_mail),
                  label: Text(label),
                ),
              ),
            ),
          ),
          const SpeedSwitch(),
          if (widget.onEverywhere case final onEverywhere?) ...[
            const SizedBox(height: 28),
            Text(l10n.ball, style: titles),
            _Choice(
              text: l10n.ballShown,
              on: widget.preferences['ball'] != false,
              onChanged: (on) => widget.preferences['ball'] = on,
            ),
            _Choice(
              text: l10n.ballEverywhere,
              on: widget.preferences['everywhere'] == true && widget.preferences['ball'] != false,
              onChanged: onEverywhere,
            ),
          ],
          // Of the extension, chosen in the popup of its button; what is left here is what its service worker registers (web/extension/background.js)
          if (widget.preferences['sites'] case final Map<String, Object?> sites when sites.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text(l10n.sites, style: titles),
            for (final site in sites.keys)
              Row(
                children: [
                  Expanded(child: Text(site)),
                  TextButton(
                    onPressed: () => widget.preferences['sites'] = {...sites}..remove(site),
                    child: Text(l10n.remove),
                  ),
                ],
              ),
          ],
          if (widget.tuning case final tuning?) _Tuning(tuning),
          const SizedBox(height: 28),
          Text(l10n.models, style: titles),
          const SizedBox(height: 8),
          if (widget.models.offline)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(l10n.modelsOffline, style: muted),
            ),
          for (final model in widget.models.all) _Row(models: widget.models, model: model),
          const SizedBox(height: 28),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              OutlinedButton(
                onPressed: () => showAbout(context, demo: widget.demo, browser: widget.browser),
                child: Text(l10n.about),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A switch with its text.
class _Choice extends StatelessWidget {
  final String text;
  final bool on;
  final ValueChanged<bool> onChanged;
  const _Choice({required this.text, required this.on, required this.onChanged});

  @override
  Widget build(BuildContext context) =>
      SwitchListTile(title: Text(text), value: on, onChanged: onChanged, contentPadding: EdgeInsets.zero);
}

/// One entry for the tuning: what it is, how far it is, and what it has gained.
class _Tuning extends StatelessWidget {
  final Tuning tuning;
  const _Tuning(this.tuning);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tuning,
    builder: (context, _) {
      if (!tuning.possible) return const SizedBox.shrink();
      final l10n = L10n.of(context);
      final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
      final Tuning(:result, :failure) = tuning;
      return Padding(
        padding: const EdgeInsets.only(top: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(l10n.tuning, style: textTheme.titleMedium),
            Text(l10n.tuningAbout, style: TextStyle(color: colorScheme.onSurfaceVariant)),
            if (failure != null) ...[
              Text(errorText(l10n, failure), style: TextStyle(color: colorScheme.error)),
              ReportButton(failure.code),
            ] else if (result != null && tuning.progress == null)
              Text(switch (result.best) {
                _ when !result.current => l10n.tuningOld,
                [] => l10n.tuningNothing,
                final best => [
                  for (final (:lines, :level, :beforeMs, :afterMs) in best)
                    l10n.tuningGain(
                      lines == 2160 ? '4K' : '${lines}p',
                      levelLabel(l10n, level),
                      beforeMs.toStringAsFixed(2),
                      afterMs.toStringAsFixed(2),
                    ),
                ].join('  ·  '),
              }),
            if (tuning.progress case final progress?)
              Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(2)),
                  ),
                  TextButton(onPressed: tuning.cancel, child: Text(l10n.cancel)),
                ],
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonal(
                    onPressed: tuning.run,
                    child: Text(result?.current ?? false ? l10n.tuneAgain : l10n.tune),
                  ),
                  if (result?.best.isNotEmpty ?? false)
                    TextButton(onPressed: tuning.reset, child: Text(l10n.tuneReset)),
                ],
              ),
          ],
        ),
      );
    },
  );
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
            if (models.error(model) case final error?) ...[
              Text(errorText(l10n, error), style: TextStyle(color: colorScheme.error)),
              ReportButton(error.code),
            ],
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
