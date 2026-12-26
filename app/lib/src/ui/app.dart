import 'dart:ui';

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../ports/files.dart';
import '../ports/handheld.dart';
import '../ports/player.dart';
import '../ports/rife.dart';
import '../ports/app_window.dart';
import '../state/catalog.dart';
import '../state/devices.dart';
import '../state/job_queue.dart';
import '../state/models.dart';
import '../state/playback.dart';
import '../state/players.dart';
import '../state/preferences.dart';
import '../state/tuning.dart';
import 'home_page.dart';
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

  /// Opens the page of the browser extension in the store; null as long as there is none.
  final VoidCallback? onExtension;

  /// A video to play at once.
  final String? video;

  /// See [Playback.demo].
  final String? demo;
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
    this.onExtension,
    this.video,
    this.demo,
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
  late final _devices = Devices(widget.rife, widget.preferences, _models);
  late final _tuning = widget.browser ? null : Tuning(widget.rife, widget.preferences, _models, _devices);
  late final _players = widget.setsUpPlayers ? Players(widget.rife, _models, _devices.speedTest) : null;
  late final _playback = Playback(
    widget.player,
    widget.window,
    widget.preferences,
    _devices.speedTest,
    _models,
    demo: widget.demo,
    handheld: widget.handheld,
    testsItself: _testsItself,
  );
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    if (widget.video case final video?) _playback.open(video);
    _lifecycle = AppLifecycleListener(
      onHide: _playback.hide,
      onExitRequested: () async {
        _models.cancelAll();
        _tuning?.cancel();
        await (_queue.cancelAll(), _playback.quit()).wait;
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _queue.dispose();
    _playback.dispose();
    _tuning?.dispose();
    _players?.dispose();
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
    child: Scaffold(
      body: HomePage(
        rife: widget.rife,
        files: widget.files,
        preferences: widget.preferences,
        catalog: _catalog,
        queue: _queue,
        playback: _playback,
        devices: _devices,
        tuning: _tuning,
        players: _players,
        onExtension: widget.onExtension,
        sections: [
          for (final section in Section.values)
            if (section != Section.downloads || widget.onDownloads != null) section,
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
