import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../l10n/generated/app_localizations.dart';
import '../model/found_player.dart';
import '../model/smoothing.dart';
import '../ports/files.dart';
import '../ports/rife.dart';
import '../state/players.dart';
import 'labels.dart';
import 'room.dart';

/// The players that the user has, and one button for each: new frames in them.
class PlayersPage extends StatefulWidget {
  final Players players;
  final Files files;

  /// What the player of this program uses, which a player begins with.
  final Preset preset;

  /// Opens the page of the browser extension in the store; null as long as there is none.
  final VoidCallback? onExtension;
  const PlayersPage({
    super.key,
    required this.players,
    required this.files,
    required this.preset,
    required this.onExtension,
  });

  @override
  State<PlayersPage> createState() => _PlayersPageState();
}

class _PlayersPageState extends State<PlayersPage> {
  Players get _players => widget.players;

  @override
  void initState() {
    super.initState();
    unawaited(_players.look());
  }

  Future<void> _choose() async {
    if (await widget.files.pickFolder() case final folder?) await _players.lookIn(folder);
  }

  Future<void> _setUp(FoundPlayer player) async {
    final chosen = await showDialog<({Preset preset, bool always})>(
      context: context,
      builder: (context) => _SetupDialog(players: _players, player: player, preset: widget.preset),
    );
    if (chosen != null) await _players.setUp(player, chosen.preset, always: chosen.always);
  }

  Future<void> _restore(FoundPlayer player) async {
    final l10n = L10n.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.restorePlayer(player.name)),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(child: _Changes(_players.planRestore(player), folder: player.id)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.restore)),
        ],
      ),
    );
    if (sure ?? false) await _players.restore(player);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _players,
    builder: (context, _) {
      final l10n = L10n.of(context);
      final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
      return ListView(
        children: [
          if (_players.failure case final failure?)
            Text(errorText(l10n, failure))
          else if (_players.all case final all?) ...[
            for (final player in all) Padding(padding: const EdgeInsets.only(bottom: 12), child: _card(l10n, player)),
            if (all.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(l10n.noPlayers)),
          ] else
            const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
          if (widget.onExtension case final open?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _Row(
                title: l10n.browserExtension,
                lines: [Text(l10n.browserExtensionAbout, style: muted)],
                buttons: [FilledButton(onPressed: open, child: Text(l10n.openStore))],
              ),
            ),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_open),
                label: Text(l10n.chooseFolder),
                onPressed: _players.busy == null ? _choose : null,
              ),
              Text(_players.nothingThere ? l10n.noPlayerThere : l10n.chooseFolderAbout, style: muted),
            ],
          ),
        ],
      );
    },
  );

  Widget _card(L10n l10n, FoundPlayer player) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final muted = textTheme.bodyMedium!.copyWith(color: colorScheme.onSurfaceVariant);
    final busy = _players.busy == player.id;
    final checked = _players.checkOf(player);
    VoidCallback? free(VoidCallback act) => _players.busy == null ? act : null;
    return _Row(
      title: player.name,
      place: player.id,
      lines: [
        if (busy) ...[
          Text(l10n.playerWorking, style: muted),
          const Padding(padding: EdgeInsets.only(top: 4), child: LinearProgressIndicator()),
        ] else ...[
          if (checked case (newFrames: _, :final failure?)) ...[
            Text(errorText(l10n, failure), style: TextStyle(color: colorScheme.error)),
            if (failure.code == 'no_new_frames')
              SelectableText(
                failure.message,
                style: textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant),
              ),
          ] else if (checked case (:final newFrames, failure: null))
            Row(
              spacing: 6,
              children: [
                Icon(Icons.check_circle, size: 18, color: colorScheme.primary),
                Expanded(child: Text(l10n.playerWorks(newFrames))),
              ],
            )
          else
            Text(_stateText(l10n, player), style: muted),
          if (player.setup case PlayerSetup(:final key, :final statusKey)
              when (player.state == SetupState.setUp || player.state == SetupState.update) && !player.hasMenu)
            Text(
              [
                if (key.isNotEmpty) l10n.playerKey(key),
                if (statusKey.isNotEmpty) l10n.playerStatusKey(statusKey),
              ].join(l10n.localeName == 'zh' ? '，' : '. '),
              style: muted,
            ),
          if (player.hasMenu && player.state == SetupState.setUp) Text(l10n.playerMenu, style: muted),
          if (player.others.isNotEmpty && player.state != SetupState.needs)
            Text(l10n.otherScript(player.others.join(l10n.comma)), style: muted),
        ],
      ],
      buttons: switch (player.state) {
        SetupState.ready => [FilledButton(onPressed: free(() => _setUp(player)), child: Text(l10n.setUp))],
        SetupState.update => [
          TextButton(onPressed: free(() => _restore(player)), child: Text(l10n.restore)),
          FilledButton(onPressed: free(() => _setUp(player)), child: Text(l10n.renew)),
        ],
        SetupState.setUp => [
          TextButton(onPressed: free(() => _restore(player)), child: Text(l10n.restore)),
          TextButton(onPressed: free(() => _setUp(player)), child: Text(l10n.change)),
          OutlinedButton(onPressed: free(() => _players.check(player)), child: Text(l10n.check)),
        ],
        SetupState.unfinished => [FilledButton(onPressed: free(() => _restore(player)), child: Text(l10n.restore))],
        SetupState.needs || SetupState.impossible => const [],
      },
    );
  }

  static String _stateText(L10n l10n, FoundPlayer player) => switch (player) {
    FoundPlayer(state: SetupState.ready) => l10n.playerReady,
    FoundPlayer(state: SetupState.setUp, setup: PlayerSetup(:final level, :final always)?) => [
      l10n.playerSetUp,
      if (Preset.of(level) case final preset?) presetLabel(l10n, preset) else levelLabel(l10n, level),
      _startText(l10n, player, always: always),
    ].join(' · '),
    FoundPlayer(state: SetupState.update) => l10n.playerUpdate,
    FoundPlayer(state: SetupState.unfinished) => l10n.playerUnfinished,
    FoundPlayer(reason: 'vapoursynth') => l10n.needsVapourSynth,
    FoundPlayer(reason: 'plugin_folder') => l10n.needsPluginFolder,
    FoundPlayer(reason: 'settings') => l10n.needsSettings,
    FoundPlayer(reason: 'scripts_off') => l10n.needsScripts,
    FoundPlayer(reason: 'settings_in_file') => l10n.needsRegistry,
    FoundPlayer(reason: 'setup_damaged') => l10n.errorSetupDamaged,
    FoundPlayer(reason: 'program_too_old') => l10n.setUpByNewer,
    _ => l10n.noSafeWay,
  };
}

String _startText(L10n l10n, FoundPlayer player, {required bool always}) => always
    ? l10n.startAlways
    : player.hasMenu
    ? l10n.startInMenu
    : l10n.startWithKey;

/// A player, or something else that can have new frames.
class _Row extends StatelessWidget {
  final String title;
  final String? place;
  final List<Widget> lines;
  final List<Widget> buttons;
  const _Row({required this.title, this.place, required this.lines, required this.buttons});

  /// The name with the place behind it, or below where that has no room.
  Widget _heading(TextTheme textTheme, ColorScheme colorScheme) => LayoutBuilder(
    builder: (context, constraints) {
      final name = Text(title, style: textTheme.titleMedium);
      if (place == null) return name;
      final folder = Text(
        place!,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant),
      );
      final least =
          widthOf(context, [title], textTheme.titleMedium) + 12 + widthOf(context, [r'C:\folder'], folder.style);
      return constraints.maxWidth < least
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, folder])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              spacing: 12,
              children: [
                name,
                Expanded(child: folder),
              ],
            );
    },
  );

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final text = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [_heading(textTheme, colorScheme), ...lines],
            );
            final side = Wrap(spacing: 8, runSpacing: 8, children: buttons);
            return constraints.maxWidth < 560
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [text, side])
                : Row(
                    spacing: 16,
                    children: [
                      Expanded(child: text),
                      side,
                    ],
                  );
          },
        ),
      ),
    );
  }
}

/// Quality, when it runs, and what changes in the folder of the player. Nothing is written before the button.
class _SetupDialog extends StatefulWidget {
  final Players players;
  final FoundPlayer player;
  final Preset preset;
  const _SetupDialog({required this.players, required this.player, required this.preset});

  @override
  State<_SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<_SetupDialog> {
  late Preset _preset = Preset.of(widget.player.setup?.level) ?? widget.preset;
  late bool _always = widget.player.setup?.always ?? true;
  late Future<List<FileChange>> _plan = _ask();

  Future<List<FileChange>> _ask() => widget.players.planSetup(widget.player, _preset, always: _always);

  void _set({Preset? preset, bool? always}) => setState(() {
    _preset = preset ?? _preset;
    _always = always ?? _always;
    _plan = _ask();
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final FoundPlayer(:name, :id, :others) = widget.player;
    final titles = Theme.of(context).textTheme.titleSmall;
    return AlertDialog(
      title: Text(l10n.setUpPlayer(name)),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.speedOrQuality, style: titles),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in Preset.values)
                    ChoiceChip(
                      label: Text(presetLabel(l10n, preset)),
                      selected: preset == _preset,
                      onSelected: (_) => _set(preset: preset),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text(l10n.whenItRuns, style: titles),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final always in const [true, false])
                    ChoiceChip(
                      label: chipText(_startText(l10n, widget.player, always: always)),
                      selected: always == _always,
                      onSelected: (_) => _set(always: always),
                    ),
                ],
              ),
              if (others.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _always || widget.player.hasMenu
                      ? l10n.otherReplaced(others.join(l10n.comma))
                      : l10n.otherStays(others.join(l10n.comma)),
                ),
              ],
              const SizedBox(height: 20),
              _Changes(_plan, folder: id, restorable: true),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FutureBuilder(
          future: _plan,
          builder: (context, plan) => FilledButton(
            onPressed: plan.hasData ? () => Navigator.pop(context, (preset: _preset, always: _always)) : null,
            child: Text(widget.player.setup == null ? l10n.setUp : l10n.apply),
          ),
        ),
      ],
    );
  }
}

/// How many files of [plan] change, in one line. A click opens their places in [folder], with the lines that come and go.
class _Changes extends StatelessWidget {
  final Future<List<FileChange>> plan;
  final String folder;

  /// Whether to say that it can be taken back.
  final bool restorable;
  const _Changes(this.plan, {required this.folder, this.restorable = false});

  String _inAll(L10n l10n, List<FileChange> changes) {
    int count(List<String> kinds) => changes.where((c) => kinds.contains(c.change)).length;
    final parts = [
      if (count(['add']) case final n when n > 0) l10n.filesAdded(n),
      if (count(['replace', 'edit']) case final n when n > 0) l10n.filesChanged(n),
      if (count(['remove']) case final n when n > 0) l10n.filesRemoved(n),
      if (count(['restore']) case final n when n > 0) l10n.filesRestored(n),
      if (count(['settings']) > 0) l10n.settingsChanged,
      if (restorable) l10n.canBeRestored,
    ].join(l10n.localeName == 'zh' ? '，' : ', ');
    return toBeginningOfSentenceCase(l10n.changesInAll(parts));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: plan,
    builder: (context, plan) {
      final l10n = L10n.of(context);
      final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
      if (plan.error case final RifeException error) {
        return Text(errorText(l10n, error), style: TextStyle(color: colorScheme.error));
      }
      final changes = plan.data;
      if (changes == null) return const LinearProgressIndicator();
      if (changes.isEmpty) return Text(l10n.nothingChanges);
      final code = textTheme.bodySmall!.copyWith(fontFamily: 'Consolas', fontFamilyFallback: const ['monospace']);
      return ExpansionTile(
        title: Text(_inAll(l10n, changes), style: textTheme.bodyMedium),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        shape: const Border(),
        dense: true,
        // What would be lost is seen without a click
        initiallyExpanded: changes.any((c) => c.changedSince),
        children: [
          for (final FileChange(:file, :change, :added, :removed, :changedSince) in changes) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                SizedBox(
                  width: 64,
                  child: Text(switch (change) {
                    'add' => l10n.fileAdded,
                    'replace' => l10n.fileReplaced,
                    'edit' => l10n.fileEdited,
                    'remove' => l10n.fileRemoved,
                    'settings' => l10n.fileSettings,
                    _ => l10n.fileRestored,
                  }, style: TextStyle(color: colorScheme.onSurfaceVariant)),
                ),
                Expanded(child: Text(p.windows.isWithin(folder, file) ? p.windows.relative(file, from: folder) : file)),
              ],
            ),
            if (changedSince)
              Padding(
                padding: const EdgeInsets.only(left: 76),
                child: Text(l10n.changedSince, style: TextStyle(color: colorScheme.error)),
              ),
            if (added.isNotEmpty || removed.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(left: 76, bottom: 4),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: colorScheme.surfaceContainer, borderRadius: BorderRadius.circular(6)),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(
                    [for (final line in removed) '- $line', for (final line in added) '+ $line'].join('\n'),
                    style: code,
                    softWrap: false,
                  ),
                ),
              ),
          ],
        ],
      );
    },
  );
}
