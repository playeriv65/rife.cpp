import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/act.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/device_page.dart';
import 'package:rife_panel/src/ui/player/menu.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

const _film = 'blob:http://localhost/1#%E7%94%B5%E5%BD%B1%20a.mp4';

/// The interface as a web page has it: with a player that can do less, and the picture below Flutter's.
void main() {
  late PinnedFiles files;
  late MemoryPlayer player;
  late MemoryRife rife;
  late MemoryStore store;
  late int downloads;
  setUpAll(loadRoboto);
  setUp(() {
    files = PinnedFiles();
    rife = MemoryRife();
    store = MemoryStore();
    downloads = 0;
    player = MemoryPlayer()
      ..acts = Act.values.toSet().difference(const {
        Act.screenshot,
        Act.screenshotFilm,
        Act.smallWindow,
        Act.onTop,
        Act.showFile,
      })
      ..settings = Setting.values.toSet().difference(const {
        Setting.crop,
        Setting.rotation,
        Setting.soundTrack,
        Setting.loudest,
      })
      ..halves = const [RightHalf.film];
  });

  Future<void> open(WidgetTester tester, {Size size = const Size(1200, 720), bool onPlayer = true}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      PanelApp(
        rife: rife,
        files: files,
        player: player,
        window: MemoryWindow()..pictureBelow = true,
        preferences: await Preferences.load(store),
        browser: true,
        onDownloads: () => ++downloads,
      ),
    );
    await tester.pumpAndSettle();
    if (!onPlayer) return;
    await tester.tap(find.text('Player'));
    await tester.pumpAndSettle();
  }

  Future<void> play(WidgetTester tester) async {
    files.next = [_film];
    await tester.tap(find.text('Open file'));
    await tester.pumpAndSettle();
    player.status!.add(
      const PlayerStatus(
        address: _film,
        title: '电影 a.mp4',
        width: 1920,
        height: 1080,
        sourceFps: 24,
        fps: 24,
        duration: Duration(minutes: 10),
        position: Duration(minutes: 1),
        media: Media(entries: [Entry(_film, current: true), Entry('blob:http://localhost/2#b.mp4')]),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('begins with the device, and the sections lie below in a narrow window', (tester) async {
    await open(tester, onPlayer: false);
    expect(find.byType(DevicePage), findsOneWidget);
    expect(find.byType(NavigationRail), findsWidgets);
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Models'), findsOneWidget);
  });

  testWidgets('an entry leads to the packages, and the page stays where it is', (tester) async {
    await open(tester);
    for (final size in const [Size(1200, 720), Size(400, 800)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(find.text('Open file'), findsOneWidget);
    }
    expect(downloads, 2);
  });

  testWidgets('a browser without WebGPU says so at once and leads to the packages', (tester) async {
    rife
      ..failing.add('device.list')
      ..failure = 'no_webgpu';
    await open(tester, size: const Size(400, 800));
    expect(find.textContaining('offers no WebGPU'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Download'));
    expect(downloads, 1);
  });

  testWidgets('a tool saves its result, and what was made is deleted with its line', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Frame interpolation'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Subtitles and chapters'), findsOneWidget);
    files.next = [_film];
    await tester.tap(find.text('Choose files'));
    await tester.pump();
    final run = rife.runs.single;
    expect(run.arguments['input'], _film);
    const made = 'blob:http://localhost/7#film_60fps.mp4';
    run.finish(made);
    await tester.pumpAndSettle();
    expect(find.textContaining('film_60fps.mp4'), findsOneWidget);
    expect(find.text('Open folder'), findsNothing);
    await tester.tap(find.text('Save'));
    expect(files.shown, [made]);
    expect(files.released, isEmpty);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(files.released, [made]);
  });

  testWidgets('no speed test runs before somebody asks for it', (tester) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 10));
    expect(rife.speedTests, isEmpty);
  });

  testWidgets('what the player cannot do is nowhere', (tester) async {
    await open(tester);
    await play(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    expect(player.commands.where((command) => command.first == 'screenshot'), isEmpty);
    expect(find.byIcon(Icons.picture_in_picture_alt), findsNothing);
    await tester.tap(find.byIcon(Icons.aspect_ratio));
    await tester.pumpAndSettle();
    expect(find.text('Aspect ratio'), findsOneWidget);
    for (final text in ['Rotation', 'Screenshot']) {
      expect(find.text(text), findsNothing);
    }
    await tester.tapAt(const Offset(500, 300), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    final names = [for (final line in tester.widgetList<MenuLine>(find.byType(MenuLine))) line.name];
    expect(names, contains('Copy the picture'));
    expect(names, isNot(contains('Screenshot')));
    expect(names, isNot(contains('Show in folder')));
  });

  testWidgets('the list has the names of the files, and they are not kept for the next visit', (tester) async {
    await open(tester);
    await play(tester);
    await tester.tap(find.byIcon(Icons.video_library_outlined));
    await tester.pumpAndSettle();
    expect(find.text('b.mp4'), findsOneWidget);
    player.position.value = const Duration(minutes: 1);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect([for (final command in player.commands) command.first], contains('write-watch-later-config'));
    expect(store.values['recent'], isNull);
  });

  testWidgets('a finger calls the bars and sends them away, and does not pause', (tester) async {
    await open(tester);
    await play(tester);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fullscreen), findsNothing);
    await tester.tapAt(const Offset(500, 300));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fullscreen), findsOneWidget);
    await tester.tapAt(const Offset(500, 300));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fullscreen), findsNothing);
    expect(player.commands.where((command) => '$command' == '[cycle, pause]'), isEmpty);
  });

  testWidgets('on a phone the choice of the quality is one tap away, and nothing offers what the browser lacks', (
    tester,
  ) async {
    player.acts = player.acts.difference(const {Act.fullScreen});
    await open(tester, size: const Size(390, 844));
    await play(tester);
    await tester.tap(find.text('Balanced'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quality').last);
    await tester.pumpAndSettle();
    expect(store.values['level'], 'quality');
    expect(find.byIcon(Icons.fullscreen), findsNothing);
  });

  testWidgets('a browser without WebGPU plays on and says what is missing', (tester) async {
    await open(tester);
    await play(tester);
    player.status!.addError(const PlayerException('no_webgpu', ''));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.auto_awesome_motion));
    await tester.pumpAndSettle();
    expect(find.textContaining('offers no WebGPU'), findsOneWidget);
  });
}
