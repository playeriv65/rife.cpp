import 'dart:ui';

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/comparison.dart';
import '../model/found_browser.dart';
import '../ports/browsers.dart';
import '../ports/comparison_store.dart';
import '../ports/files.dart';
import '../ports/handheld.dart';
import '../ports/player.dart';
import '../ports/reports.dart';
import '../ports/rife.dart';
import '../ports/app_window.dart';
import '../state/browser_extension.dart';
import '../state/browsing.dart';
import '../state/catalog.dart';
import '../state/demo_comparison.dart';
import '../state/devices.dart';
import '../state/job_queue.dart';
import '../state/log.dart';
import '../state/models.dart';
import '../state/playback.dart';
import '../state/players.dart';
import '../state/preferences.dart';
import '../state/reporter.dart';
import '../state/speed_reports.dart';
import '../state/tuning.dart';
import 'about.dart';
import 'home_page.dart';
import 'report.dart';
import 'theme.dart';

class PanelApp extends StatefulWidget {
  final Rife rife;
  final Files files;
  final Player player;
  final AppWindow window;
  final Preferences preferences;

  /// The phone or tablet; null on a computer.
  final Handheld? handheld;

  /// Whether this is a web page: it begins with the player, and results are saved from the list of the tools.
  final bool browser;

  /// Whether that page is the home of the browser extension: it brings its model and prepares itself, and what is chosen counts for the videos of other pages too.
  final bool extension;

  /// Opens the page with the packages; null where the program is one of them.
  final VoidCallback? onDownloads;

  /// Whether other players on this computer can be set up from here.
  final bool setsUpPlayers;

  /// The browsers that can have our extension; null where it is not put into them.
  final Browsers? browsers;

  /// See [BrowserExtension.stores].
  final Map<BrowserKind, String> stores;

  /// For the browser among the tools; null where there is none.
  final BrowserParts? browserParts;

  /// A video to play at once.
  final String? video;

  /// Films that the system hands over later, for which people chose this program there.
  final Stream<String>? handed;

  /// Whether the system shows menus of this program outside of its window.
  final bool menuBar;

  /// The film that comes with the program; null where it is missing.
  final Demo? demo;

  /// Where comparisons of it stay; null: there are none.
  final ComparisonStore? comparisons;

  final Log? log;

  /// Where reports go; null: none can be sent.
  final Reports? reports;

  /// `web` or the kind of system, and the system with its version, for reports.
  final String platform, system;

  /// Asks for a report from outside of the interface.
  final Stream<AskedReport>? reportAsked;

  /// See [Reporter].
  final Future<String> Function()? videosOfPages;
  const PanelApp({
    super.key,
    required this.rife,
    required this.files,
    required this.player,
    required this.window,
    required this.preferences,
    this.handheld,
    this.browser = false,
    this.extension = false,
    this.onDownloads,
    this.setsUpPlayers = false,
    this.browsers,
    this.stores = const {},
    this.browserParts,
    this.video,
    this.handed,
    this.menuBar = false,
    this.demo,
    this.comparisons,
    this.log,
    this.reports,
    this.platform = '',
    this.system = '',
    this.reportAsked,
    this.videosOfPages,
  });

  @override
  State<PanelApp> createState() => _PanelAppState();
}

class _PanelAppState extends State<PanelApp> {
  /// A page of the site would load 11 MB for it that nobody has asked for.
  late final _testsItself = !widget.browser || widget.extension;
  late final _catalog = Catalog.load(widget.rife);
  late final _queue = JobQueue(widget.rife);
  late final _models = Models(
    widget.rife,
    widget.preferences,
    () async => (await _catalog).reload(widget.rife, 'model.list'),
  );
  late final _devices = Devices(widget.rife, widget.preferences, _models, onTested: (test) => _speeds?.tested(test));
  late final _tuning = widget.browser ? null : Tuning(widget.rife, widget.preferences, _models, _devices);
  late final _players = widget.setsUpPlayers ? Players(widget.rife, _models, _devices.speedTest) : null;
  late final _browserExtension = switch (widget.browsers) {
    final browsers? => BrowserExtension(browsers, widget.preferences, stores: widget.stores),
    null => null,
  };
  late final _playback = Playback(
    widget.player,
    widget.window,
    widget.preferences,
    _devices.speedTest,
    _models,
    demo: widget.demo?.address,
    handheld: widget.handheld,
    testsItself: _testsItself,
    log: widget.log,
  );
  late final _comparison = switch (widget) {
    PanelApp(:final demo?, :final comparisons?) => DemoComparison(
      widget.rife,
      _playback,
      _models,
      comparisons,
      demo,
      version,
    ),
    _ => null,
  };
  late final _reporter = switch (widget) {
    PanelApp(:final reports?, :final log?) => Reporter(
      reports,
      log,
      widget.preferences,
      _devices,
      program: 'RIFE Kit $version',
      platform: widget.platform,
      system: widget.system,
      videosOfPages: widget.videosOfPages,
    ),
    _ => null,
  };
  late final SpeedReports? _speeds = switch (widget.reports) {
    final reports? => SpeedReports(
      reports,
      widget.preferences,
      _devices,
      program: 'RIFE Kit $version',
      platform: widget.platform,
      system: widget.system,
    ),
    null => null,
  };
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    if (widget.video case final video?) _playback.open(video);
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _playback.hide();
        widget.log?.hidden();
      },
      onShow: () {
        _playback.controls.wake(); // the film is paused on a phone, and a still picture alone looks as if it hung
        widget.log?.show();
      },
      onExitRequested: () async {
        _models.cancelAll();
        _comparison?.end();
        _tuning?.cancel();
        await (_queue.cancelAll(), _playback.quit()).wait;
        widget.log?.end();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _queue.dispose();
    _comparison?.dispose();
    _playback.dispose();
    _tuning?.dispose();
    _players?.dispose();
    _browserExtension?.dispose();
    _devices.dispose();
    _models.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.preferences,
    builder: (context, home) => MaterialApp(
      title: 'RIFE Kit',
      debugShowCheckedModeBanner: false,
      theme: panelTheme(Brightness.light),
      darkTheme: panelTheme(Brightness.dark),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: switch (widget.preferences.chosenLanguage) {
        final code? => Locale(code),
        null => null,
      },
      home: home,
    ),
    child: Reporting(
      reporter: _reporter,
      speeds: _speeds,
      files: widget.files,
      child: HomePage(
        rife: widget.rife,
        reportAsked: widget.reportAsked,
        handed: widget.handed,
        menuBar: widget.menuBar,
        files: widget.files,
        preferences: widget.preferences,
        catalog: _catalog,
        queue: _queue,
        playback: _playback,
        comparison: _comparison,
        devices: _devices,
        tuning: _tuning,
        players: _players,
        browserExtension: _browserExtension,
        browserParts: widget.browserParts,
        sections: [
          for (final section in Section.values)
            if (switch (section) {
              Section.downloads => widget.onDownloads != null,
              Section.browser => widget.browserParts != null,
              _ => true,
            })
              section,
        ],
        start: widget.video == null ? Section.startOf(widget.preferences) : Section.player,
        barBelow: widget.browser || widget.handheld != null,
        browser: widget.browser,
        extension: widget.extension,
        testsItself: _testsItself,
        onDownloads: widget.onDownloads,
        models: _models,
      ),
    ),
  );
}
