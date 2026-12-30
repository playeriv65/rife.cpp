import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/smoothing.dart';
import '../ports/files.dart';
import '../ports/rife.dart';
import '../state/browser_extension.dart';
import '../state/browsing.dart';
import '../state/catalog.dart';
import '../state/devices.dart';
import '../state/job_queue.dart';
import '../state/models.dart';
import '../state/options.dart';
import '../state/demo_comparison.dart';
import '../state/playback.dart';
import '../state/players.dart';
import '../state/preferences.dart';
import '../state/tuning.dart';
import 'browsers_page.dart';
import 'browser/browser_page.dart';
import 'compare_page.dart';
import 'device_page.dart';
import 'drop_area.dart';
import 'labels.dart';
import 'menu_bar.dart';
import 'options_form.dart';
import 'player/play_page.dart';
import 'players_page.dart';
import 'queue_list.dart';
import 'report.dart';
import 'room.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'tools_page.dart';

/// The entries of the sidebar.
enum Section {
  device(Icons.memory),
  player(Icons.play_circle_outline),

  /// New frames in the videos of web sites, on a phone: a page over the others.
  browser(Icons.public),
  tools(Icons.grid_view),

  /// Leads to another page.
  downloads(Icons.download),
  settings(Icons.settings_outlined);

  final IconData icon;
  const Section(this.icon);

  /// With which of these the program opens, and under which name [Preferences] keeps the choice.
  static const _starts = [device, player, browser, tools], startKey = 'open_with';
  static List<Section> startsOf(List<Section> sections) => [
    for (final section in _starts)
      if (sections.contains(section)) section,
  ];
  static Section startOf(Preferences preferences, List<Section> sections) =>
      startsOf(sections).where((section) => section.name == preferences[startKey]).firstOrNull ?? device;

  String label(L10n l10n, {required bool extension}) => switch (this) {
    tools => l10n.tools,
    player => l10n.player,
    browser => l10n.webBrowser,
    device => l10n.thisDevice,
    downloads => extension ? l10n.desktop : l10n.download,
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
  final DemoComparison? comparison;
  final Devices devices;
  final Models models;

  /// null in a browser.
  final Tuning? tuning;

  /// null where no players are set up.
  final Players? players;

  /// null where the extension is not put into browsers.
  final BrowserExtension? browserExtension;

  /// See [PanelApp.browserParts].
  final BrowserParts? browserParts;

  final List<Section> sections;

  /// The first page.
  final Section start;

  /// Whether the sections are below where the window is narrow.
  final bool barBelow;
  final bool browser;

  /// See [PanelApp.extension].
  final bool extension;

  /// Whether it times the GPU without being asked.
  final bool testsItself;

  /// See [PanelApp.onDownloads].
  final VoidCallback? onDownloads;

  /// See [PanelApp.handed].
  final Stream<String>? handed;

  /// See [PanelApp.menuBar].
  final bool menuBar;

  /// See [PanelApp.reportAsked].
  final Stream<AskedReport>? reportAsked;

  const HomePage({
    super.key,
    required this.rife,
    required this.files,
    required this.preferences,
    required this.catalog,
    required this.queue,
    required this.playback,
    required this.comparison,
    required this.devices,
    required this.models,
    required this.tuning,
    required this.players,
    required this.browserExtension,
    required this.browserParts,
    required this.sections,
    required this.start,
    required this.barBelow,
    required this.browser,
    required this.extension,
    required this.testsItself,
    required this.onDownloads,
    required this.reportAsked,
    required this.handed,
    required this.menuBar,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Catalog? _catalog;
  RifeException? _failure;
  Map<Tool, Options> _options = const {};
  late Section _section = widget.start == Section.browser ? Section.device : widget.start; // below the browser

  /// The one that is open in [Section.tools]; null: the list of them.
  Tool? _tool;

  /// Where a file is being dragged.
  Offset? _drag;
  Comparison _comparison = const Comparison();

  StreamSubscription<String>? _handed, _asked;

  /// While the browser is open: that, and its page.
  Browsing? _browsing;
  Route<void>? _browser;

  @override
  void initState() {
    super.initState();
    _load();
    _handed = (widget.handed ?? widget.playback.handheld?.handed)?.listen((film) {
      _leaveBrowser();
      _select(Section.player);
      widget.playback.open(film);
    });
    if (widget.browserParts?.pages case final pages?) {
      _asked = pages.asked.listen(_browse);
      pages.opened.then((address) => address == null ? null : _browse(address));
    }
    widget.playback.window.setDark(_section == Section.player);
    if (widget.start != Section.browser) return _measureRates(_section);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_section == Section.device) _browse(); // unless a film has come from another app
    });
  }

  @override
  void dispose() {
    _handed?.cancel();
    _asked?.cancel();
    super.dispose();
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

  /// The page about the GPU shows more than the player needs.
  void _measureRates(Section section) {
    if (section == Section.device && widget.testsItself) widget.devices.measureRates();
  }

  void _select(Section section) {
    if (section == Section.downloads) return widget.onDownloads!();
    if (section == Section.browser) return unawaited(_browse());
    _show(section);
  }

  void _show(Section section) {
    if (section == Section.player) {
      widget.devices.endOthers();
      widget.tuning?.cancel();
    } else {
      widget.playback.pause();
    }
    _measureRates(section);
    widget.playback.window.setDark(section == Section.player);
    setState(() {
      _section = section;
      _tool = null;
    });
  }

  /// Closes what [page] has opened over itself.
  void _uncover(Route<void> page) => Navigator.of(context).popUntil((one) => one == page);

  void _leaveBrowser() {
    final browser = _browser;
    if (browser == null) return;
    _uncover(browser);
    Navigator.of(context).pop();
  }

  /// Opens the browser, with [address] or as it was left. Whoever leaves it is where they were before.
  Future<void> _browse([String? address]) async {
    if (_browsing case final open?) {
      if (address == null) return;
      _uncover(_browser!);
      return open.show(address);
    }
    if (!mounted) return;
    final before = _section;
    _show(Section.browser);
    widget.playback.makeRoom(); // the videos of pages need the GPU too
    final browsing = _browsing = Browsing(
      widget.browserParts!,
      widget.preferences,
      widget.playback.models,
      widget.playback.speedTest,
    );
    if (address != null) browsing.show(address);
    await Navigator.of(context).push(_browser = MaterialPageRoute(builder: (_) => BrowserPage(browsing: browsing)));
    _browsing = _browser = null;
    browsing.dispose();
    if (mounted && _section == Section.browser) _show(before);
  }

  /// [at]: where they were dropped.
  void _open(List<XFile> files, {Offset? at}) {
    if (files.isEmpty) return;
    if (_section != Section.tools) {
      _select(Section.player);
      widget.playback.open(files.map(widget.files.take).toList().first);
      return;
    }
    files = [for (final file in files) XFile(widget.files.take(file), name: file.name)];
    final tool = switch (_tool) {
      null => _toolAt(at),
      final open => open.takesFiles ? open : Tool.interpolate,
    };
    setState(() => _tool = tool);
    switch (tool) {
      case Tool.interpolate || Tool.slowMotion:
        final options = _options[tool];
        if (options == null) return;
        final Options(:action, :arguments) = options;
        widget.tuning?.cancel();
        for (final file in files) {
          widget.queue.add(Job(action, file, arguments));
        }
      case Tool.compare:
        setState(
          () => _comparison = switch ((files, _comparison)) {
            ([final original, final result, ...], _) => Comparison(original: original, result: result),
            ([final file], Comparison(original: _?, result: null)) => _comparison.withResult(file),
            _ => Comparison(original: files.first),
          },
        );
      case Tool.players || Tool.browsers:
        break;
    }
  }

  /// The tool of the list for a file at [place]: the one there, else that for new frames.
  Tool _toolAt(Offset? place) => place == null ? Tool.interpolate : ToolsPage.toolAt(place) ?? Tool.interpolate;

  Future<void> _pick({bool multiple = false}) async => _open(await widget.files.pick(multiple: multiple));

  Future<void> _pickFor(Comparison Function(XFile) place) async {
    if (await widget.files.pick(multiple: false) case [final file]) {
      setState(() => _comparison = place(XFile(widget.files.take(file), name: file.name)));
    }
  }

  void _remove(Job job) {
    widget.queue.remove(job);
    if (job.state case Done(:final output)) widget.files.release(output.path);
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
    data: panelTheme(_section == Section.player ? Brightness.dark : MediaQuery.platformBrightnessOf(context)),
    child: ReportDialogs(
      asked: widget.reportAsked,
      preferences: widget.preferences,
      devices: widget.devices,
      tuning: widget.tuning,
      playback: widget.playback,
      comparison: widget.comparison,
      queue: widget.queue,
      models: widget.models,
      child: Builder(
        builder: (context) {
          final page = _page(context);
          return widget.menuBar
              ? AppMenuBar(
                  sections: widget.sections,
                  onSection: _select,
                  onOpen: _pick,
                  playback: widget.playback,
                  child: page,
                )
              : page;
        },
      ),
    ),
  );

  Widget _page(BuildContext context) {
    final l10n = L10n.of(context);
    return DropTarget(
      onDragEntered: (details) => setState(() => _drag = details.globalPosition),
      onDragUpdated: (details) => setState(() => _drag = details.globalPosition),
      onDragExited: (_) => setState(() => _drag = null),
      onDragDone: (details) => _open(details.files, at: details.globalPosition),
      child: ListenableBuilder(
        listenable: widget.playback,
        builder: (context, content) {
          final alone = _section == Section.player && widget.playback.alone;
          final narrow = widget.barBelow && MediaQuery.sizeOf(context).width < 600;
          return Scaffold(
            bottomNavigationBar: narrow && !alone ? _bar(l10n) : null,
            body: Builder(
              builder: (context) => Row(
                children: [
                  if (!narrow && !alone) _side(context),
                  Expanded(
                    // Beside the sections nothing is covered at the left
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: !narrow && !alone,
                      child: SafeArea(
                        left: !alone,
                        top: !alone,
                        right: !alone,
                        // The other pages scroll on below it
                        bottom: !alone && _section == Section.player,
                        child: content!,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
        child: switch ((_section, _catalog, _failure)) {
          (Section.player, _, _) => PlayPage(
            playback: widget.playback,
            comparison: widget.comparison,
            files: widget.files,
            highlighted: _drag != null,
            browser: widget.browser,
            devices: widget.devices,
            onDownloads: widget.onDownloads,
            onPick: _pick,
          ),
          (Section.device, _, _) => DevicePage(
            devices: widget.devices,
            tuning: widget.tuning,
            playback: widget.playback,
            choosesForPages: widget.extension,
            onSettings: () => _select(Section.settings),
          ),
          (Section.settings, _, _) => SettingsPage(
            models: widget.models,
            preferences: widget.preferences,
            tuning: widget.tuning,
            demo: widget.playback.demo != null,
            browser: widget.browser,
            phone: widget.playback.handheld != null,
            sections: widget.sections,
          ),
          (Section.browser, _, _) => const SizedBox.shrink(), // behind its page
          (_, _, final failure?) => ErrorView(errorText(l10n, failure), failure.code),
          (_, final catalog?, _) => _workshop(l10n, catalog),
          _ => const SizedBox.shrink(),
        },
      ),
    );
  }

  /// The sections at the side.
  Widget _side(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainer, // the two may differ in width
    child: SafeArea(
      right: false,
      child: Column(
        children: [
          Expanded(child: _rail([...widget.sections.where((section) => section != Section.settings)])),
          IntrinsicHeight(child: _rail(const [Section.settings])),
        ],
      ),
    ),
  );

  /// The same below, where the window is narrow.
  Widget _bar(L10n l10n) => NavigationBar(
    selectedIndex: widget.sections.indexOf(_section),
    onDestinationSelected: (i) => _select(widget.sections[i]),
    destinations: [
      for (final section in widget.sections)
        NavigationDestination(icon: _iconOf(section), label: _labelOf(l10n, section)),
    ],
  );

  String _labelOf(L10n l10n, Section section) => section.label(l10n, extension: widget.extension);
  Widget _iconOf(Section section) => section == Section.tools ? _withJobs(Icon(section.icon)) : Icon(section.icon);

  Widget _rail(List<Section> sections) {
    final index = sections.indexOf(_section);
    return NavigationRail(
      labelType: NavigationRailLabelType.all,
      scrollable: true,
      backgroundColor: Colors.transparent,
      selectedIndex: index < 0 ? null : index,
      onDestinationSelected: (i) => _select(sections[i]),
      destinations: [
        for (final section in sections)
          NavigationRailDestination(icon: _iconOf(section), label: Text(_labelOf(L10n.of(context), section))),
      ],
    );
  }

  /// [icon] with the number of jobs that are not finished.
  Widget _withJobs(Widget icon) => ListenableBuilder(
    listenable: widget.queue,
    builder: (context, _) =>
        Badge.count(count: widget.queue.unfinished, isLabelVisible: widget.queue.unfinished > 0, child: icon),
  );

  /// The tools with their queue.
  Widget _workshop(L10n l10n, Catalog catalog) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        Expanded(
          child: switch (_tool) {
            null => ToolsPage(
              tools: [
                for (final tool in Tool.values)
                  if (switch (tool) {
                    Tool.players => widget.players != null,
                    Tool.browsers => widget.browserExtension != null,
                    _ => true,
                  })
                    tool,
              ],
              target: _drag == null ? null : _toolAt(_drag),
              onOpen: (tool) => setState(() => _tool = tool),
            ),
            final tool => _toolPage(context, l10n, tool, margin: pageMargin(context, constraints.maxWidth)),
          },
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.4),
          child: QueueList(
            speedTest: widget.devices.speedTest,
            margin: pageMargin(context, constraints.maxWidth),
            queue: widget.queue,
            catalog: catalog,
            onCompare: _compare,
            onShow: (output) => widget.files.show(output.path),
            onRemove: _remove,
            browser: widget.browser,
          ),
        ),
      ],
    ),
  );

  Widget _toolPage(BuildContext context, L10n l10n, Tool tool, {required double margin}) => Column(
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(margin - aroundIcon(context), 12, 0, 0), // the arrow in line with what is below
        child: Row(
          spacing: 4,
          children: [
            IconButton(
              tooltip: l10n.back,
              icon: const Icon(Icons.arrow_back),
              onPressed: () => setState(() => _tool = null),
            ),
            Expanded(child: Text(tool.label(l10n), style: Theme.of(context).textTheme.titleLarge)),
          ],
        ),
      ),
      Expanded(
        child: Padding(
          // A list goes on to the edge below
          padding: EdgeInsets.fromLTRB(margin, 12, margin, _options.containsKey(tool) ? 0 : margin),
          child: switch (tool) {
            Tool.interpolate || Tool.slowMotion => CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: OptionsForm(key: ValueKey(tool), options: _options[tool]!),
                ),
                if (widget.browser)
                  SliverToBoxAdapter(
                    child: Padding(padding: const EdgeInsets.only(top: 16), child: Text(l10n.whatIsCopied)),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: margin),
                    child: DropArea(
                      label: widget.playback.handheld == null ? l10n.dropVideos : null,
                      button: l10n.chooseFiles,
                      highlighted: _drag != null,
                      onPick: () => _pick(multiple: true),
                    ),
                  ),
                ),
              ],
            ),
            Tool.players => PlayersPage(
              players: widget.players!,
              files: widget.files,
              preset: widget.playback.preset ?? Preset.balanced,
            ),
            Tool.browsers => BrowsersPage(widget.browserExtension!),
            Tool.compare => ComparePage(
              rife: widget.rife,
              comparison: _comparison,
              highlighted: _drag != null,
              onPickOriginal: () => _pickFor(_comparison.withOriginal),
              onPickResult: () => _pickFor(_comparison.withResult),
              onClose: () => setState(() => _comparison = const Comparison()),
            ),
          },
        ),
      ),
    ],
  );
}
