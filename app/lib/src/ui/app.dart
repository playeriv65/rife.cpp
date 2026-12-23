import 'dart:ui';

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../ports/files.dart';
import '../ports/player.dart';
import '../ports/rife.dart';
import '../ports/video_area.dart';
import '../state/catalog.dart';
import '../state/job_queue.dart';
import '../state/playback.dart';
import 'home_page.dart';
import 'labels.dart';
import 'theme.dart';

class PanelApp extends StatefulWidget {
  final Rife rife;
  final Files files;
  final Player player;
  final VideoArea area;

  /// A video to play at once.
  final String? video;
  const PanelApp({
    super.key,
    required this.rife,
    required this.files,
    required this.player,
    required this.area,
    this.video,
  });

  @override
  State<PanelApp> createState() => _PanelAppState();
}

class _PanelAppState extends State<PanelApp> {
  late final _catalog = Catalog.load(widget.rife);
  late final _queue = JobQueue(widget.rife);
  late final _playback = Playback(widget.player, widget.area);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    if (widget.video case final video?) _playback.open(video);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'rife.cpp',
    debugShowCheckedModeBanner: false,
    theme: panelTheme(Brightness.light),
    darkTheme: panelTheme(Brightness.dark),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(
      body: FutureBuilder(
        future: _catalog,
        builder: (context, snapshot) => switch (snapshot) {
          AsyncSnapshot(:final data?) => HomePage(
            rife: widget.rife,
            files: widget.files,
            catalog: data,
            queue: _queue,
            playback: _playback,
          ),
          AsyncSnapshot(error: final RifeException error) => Center(child: Text(errorText(L10n.of(context), error))),
          _ => const SizedBox.shrink(),
        },
      ),
    ),
  );
}
