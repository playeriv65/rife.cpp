import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../ports/files.dart';
import '../ports/rife.dart';
import '../state/catalog.dart';
import '../state/devices.dart';
import '../state/job_queue.dart';
import '../state/models.dart';
import '../state/options.dart';
import '../state/playback.dart';
import '../state/preferences.dart';
import 'compare_page.dart';
import 'cut_page.dart';
import 'device_page.dart';
import 'drop_area.dart';
import 'labels.dart';
import 'options_form.dart';
import 'player/play_page.dart';
import 'queue_list.dart';
import 'settings_page.dart';
import 'theme.dart';

enum Tool {
  device(null, Icons.memory),
  interpolate('video.interpolate', Icons.animation),
  slowMotion('video.slow_motion', Icons.slow_motion_video),
  compress('video.compress', Icons.compress),
  cut('video.cut', Icons.content_cut),
  compare(null, Icons.compare),
  play(null, Icons.play_circle_outline),
  settings(null, Icons.settings_outlined);

  /// The action whose options the tool shows; the others have none.
  final String? action;
  final IconData icon;
  const Tool(this.action, this.icon);

  String label(L10n l10n) => switch (this) {
    device => l10n.thisDevice,
    interpolate => l10n.interpolate,
    slowMotion => l10n.slowMotion,
    compress => l10n.compress,
    cut => l10n.cut,
    compare => l10n.compare,
    play => l10n.player,
    settings => l10n.settings,
  };
}

class HomePage extends StatefulWidget {
  final Rife rife;
  final Files files;
  final Preferences preferences;
  final Future<Catalog> catalog;
  final JobQueue queue;
  final Playback playback;
  final Devices devices;
  final Models models;

  /// The first page.
  final Tool start;
  const HomePage({
    super.key,
    required this.rife,
    required this.files,
    required this.preferences,
    required this.catalog,
    required this.queue,
    required this.playback,
    required this.devices,
    required this.models,
    required this.start,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Catalog? _catalog;
  RifeException? _failure;
  Map<Tool, Options> _options = const {};
  late Tool _tool = widget.start;
  bool _dragging = false;
  XFile? _cutInput;
  Comparison _comparison = const Comparison();

  @override
  void initState() {
    super.initState();
    _load();
    widget.playback.window.setDark(_tool == Tool.play);
  }

  /// Everything but the player needs what the program offers.
  Future<void> _load() async {
    try {
      final catalog = await widget.catalog;
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _options = {
          for (final tool in Tool.values)
            if (catalog.actions[tool.action] case final action?) tool: Options(action, catalog),
        };
      });
    } on RifeException catch (e) {
      if (mounted) setState(() => _failure = e);
    }
  }

  void _select(Tool tool) {
    tool == Tool.play ? widget.devices.endOthers() : widget.playback.pause();
    widget.playback.window.setDark(tool == Tool.play);
    setState(() => _tool = tool);
  }

  void _open(List<XFile> files) {
    if (files.isEmpty) return;
    switch (_tool) {
      case Tool.device || Tool.play || Tool.settings:
        _select(Tool.play);
        widget.playback.open(files.first.path);
      case Tool.interpolate || Tool.slowMotion || Tool.compress:
        final options = _options[_tool];
        if (options == null) return;
        final Options(:action, :arguments) = options;
        for (final file in files) {
          widget.queue.add(Job(action, file, arguments));
        }
      case Tool.cut:
        setState(() => _cutInput = files.first);
      case Tool.compare:
        setState(
          () => _comparison = switch ((files, _comparison)) {
            ([final original, final result, ...], _) => Comparison(original: original, result: result),
            ([final file], Comparison(original: _?, result: null)) => _comparison.withResult(file),
            _ => Comparison(original: files.first),
          },
        );
    }
  }

  Future<void> _pick({bool multiple = false}) async => _open(await widget.files.pick(multiple: multiple));

  Future<void> _pickFor(Comparison Function(XFile) place) async {
    if (await widget.files.pick(multiple: false) case [final file]) setState(() => _comparison = place(file));
  }

  void _compare(Job job, XFile output) => setState(() {
    _tool = Tool.compare;
    _comparison = Comparison(
      original: job.input,
      result: output,
      slowdown: (job.arguments['slowdown'] as num? ?? 1).toDouble(),
    );
  });

  @override
  Widget build(BuildContext context) => AnimatedTheme(
    // Around a picture everything is dark
    data: panelTheme(_tool == Tool.play ? Brightness.dark : MediaQuery.platformBrightnessOf(context)),
    child: Builder(builder: (context) => Material(child: _page(context))),
  );

  Widget _page(BuildContext context) {
    final l10n = L10n.of(context);
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) => _open(details.files),
      child: Row(
        children: [
          ListenableBuilder(
            listenable: widget.playback,
            builder: (context, _) => _tool == Tool.play && widget.playback.status.fullScreen
                ? const SizedBox.shrink()
                : NavigationRail(
                    labelType: NavigationRailLabelType.all,
                    scrollable: true,
                    backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
                    selectedIndex: _tool.index,
                    onDestinationSelected: (i) => _select(Tool.values[i]),
                    destinations: [
                      for (final tool in Tool.values)
                        NavigationRailDestination(icon: Icon(tool.icon), label: Text(tool.label(l10n))),
                    ],
                  ),
          ),
          Expanded(
            child: switch ((_tool, _catalog, _failure)) {
              (Tool.play, _, _) => PlayPage(playback: widget.playback, highlighted: _dragging, onPick: _pick),
              (_, _, final failure?) => Center(child: Text(errorText(l10n, failure))),
              (Tool.device, _, _) => DevicePage(devices: widget.devices),
              (Tool.settings, _, _) => SettingsPage(
                models: widget.models,
                preferences: widget.preferences,
                demo: widget.playback.demo != null,
              ),
              (_, final catalog?, _) => _workshop(l10n, catalog),
              _ => const SizedBox.shrink(),
            },
          ),
        ],
      ),
    );
  }

  /// The tools that make files, with their queue.
  Widget _workshop(L10n l10n, Catalog catalog) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: switch (_tool) {
              Tool.device || Tool.play || Tool.settings => throw StateError('has a page of its own'),
              Tool.interpolate || Tool.slowMotion || Tool.compress => CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: OptionsForm(key: ValueKey(_tool), options: _options[_tool]!),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: DropArea(
                      label: l10n.dropVideos,
                      button: l10n.chooseFiles,
                      highlighted: _dragging,
                      onPick: () => _pick(multiple: true),
                    ),
                  ),
                ],
              ),
              Tool.cut => switch (_cutInput) {
                null => DropArea(label: l10n.dropVideo, button: l10n.chooseFile, highlighted: _dragging, onPick: _pick),
                final input => CutPage(
                  key: ObjectKey(input),
                  rife: widget.rife,
                  action: _options[_tool]!.action,
                  input: input,
                  onClose: () => setState(() => _cutInput = null),
                  onCut: widget.queue.add,
                ),
              },
              Tool.compare => ComparePage(
                rife: widget.rife,
                comparison: _comparison,
                highlighted: _dragging,
                onPickOriginal: () => _pickFor(_comparison.withOriginal),
                onPickResult: () => _pickFor(_comparison.withResult),
                onClose: () => setState(() => _comparison = const Comparison()),
              ),
            },
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.4),
          child: QueueList(
            queue: widget.queue,
            catalog: catalog,
            onCompare: _compare,
            onShow: (output) => widget.files.show(output.path),
          ),
        ),
      ],
    ),
  );
}
