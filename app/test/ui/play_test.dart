import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/player/video_view.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

const _film = '/v/a.mkv';

PlayerStatus _playing({
  int height = 1080,
  bool fullScreen = false,
  bool paused = false,
  int second = 1,
  double screenRate = 60,
  Smoothing? smoothing,
}) => PlayerStatus(
  address: _film,
  title: 'a film',
  screenRate: screenRate,
  width: height * 16 ~/ 9,
  height: height,
  position: Duration(seconds: second),
  sourceFps: 24,
  fps: smoothing == null ? 24 : 60,
  fullScreen: fullScreen,
  paused: paused,
  smoothing: smoothing,
);

void main() {
  late PinnedFiles files;
  late MemoryPlayer player;
  late MemoryWindow window;
  late MemoryRife rife;
  late MemoryStore store;
  setUpAll(loadRoboto);
  setUp(() {
    files = PinnedFiles();
    player = MemoryPlayer();
    window = MemoryWindow();
    rife = MemoryRife();
    store = MemoryStore();
  });

  Future<void> open(WidgetTester tester, {String? video, Size size = const Size(960, 720)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      PanelApp(
        rife: rife,
        files: files,
        player: player,
        window: window,
        preferences: await Preferences.load(store),
        video: video,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> report(WidgetTester tester, PlayerStatus status) async {
    player.status!.add(status);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('a chosen file plays, and the picture is where the page has room', (tester) async {
    await open(tester);
    expect(player.starts, 0);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    expect(player.opened.single.address, _film);
    await report(tester, _playing());
    expect(window.shownAt, tester.getRect(find.byType(VideoView)));
    expect(window.title, 'a film – rife.cpp');
    expect(window.dark, isTrue);

    await tap(tester, find.text('Cut'));
    expect(window.dark, isFalse);
    expect(window.shownAt, isNull);
    expect(player.paused, isTrue);
  });

  testWidgets('a link is typed and plays', (tester) async {
    await open(tester);
    await tap(tester, find.byIcon(Icons.link));
    await tester.enterText(find.byType(TextField), ' https://a.example/v ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(player.opened.single.address, 'https://a.example/v');
    player.status!.addError(const PlayerException('unplayable', ''));
    await tester.pumpAndSettle();
    expect(find.textContaining('yt-dlp'), findsOneWidget);
  });

  testWidgets('full screen leaves nothing but the picture', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing(fullScreen: true));
    expect(window.fullScreen, isTrue);
    expect(window.shownAt, Offset.zero & const Size(960, 720));
    expect(find.byType(NavigationRail), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(player.said, ['Smooth motion off']);
    expect(player.smoothed.last, isNull);
  });

  testWidgets('mouse and keys go to the player', (tester) async {
    await open(tester, video: _film);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.keys.first.logicalKey, LogicalKeyboardKey.space);
    await tester.tapAt(tester.getCenter(find.byType(VideoView)));
    expect(player.pointers.whereType<PointerDownEvent>(), hasLength(1));
  });

  testWidgets('after a crash the video goes on where it was', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing(fullScreen: true, second: 90));
    player.crash();
    await tester.pumpAndSettle();
    expect(window.shownAt, isNull);
    expect(window.fullScreen, isFalse);
    await tap(tester, find.text('Continue from 1:30'));
    expect(player.starts, 2);
    expect(player.opened.last, (address: _film, start: const Duration(seconds: 90)));
    await report(tester, _playing());
    expect(player.smoothed, [Quality.best, Quality.best]);
  });

  Future<void> wait(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('the speed test runs at the first start, and its result is used', (tester) async {
    await open(tester);
    await wait(tester);
    expect(rife.speedTests.single.arguments['height'], 1080);
    expect(find.textContaining('about 15 seconds'), findsOneWidget);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(rife.speedTests.last.arguments['height'], 2160);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(find.text('Best for this computer: High quality at 1080p, High quality at 4K'), findsOneWidget);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    await report(tester, _playing(height: 1440));
    expect(player.smoothed.last, Quality.high); // 7.9 ms of the 12.5 that it may take

    // The next start of the program knows it
    final speed = (store.values['speed']! as Json).entries.single;
    expect(speed.key, 'a AMD 26.10.1 4.25.lite-exits 2026-12-22 0.1.0');
    expect((speed.value! as Json).keys, ['1080', '2160']);
    await tap(tester, find.byIcon(Icons.insights));
    expect(find.text('Too slow'), findsOneWidget); // the best one at 4K: 21.5 ms of 20.8
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await wait(tester);
    expect(rife.speedTests, hasLength(2));
  });

  testWidgets('a video ends the speed test until the next start', (tester) async {
    await open(tester);
    await wait(tester);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    expect(rife.speedTests.last.aborted, isTrue);
    await report(tester, _playing(paused: true));
    await wait(tester);
    expect(rife.speedTests, hasLength(2));

    await tester.pumpWidget(const SizedBox());
    await open(tester, video: _film);
    await report(tester, _playing());
    await wait(tester);
    expect(rife.speedTests, hasLength(2)); // it was started with a video
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await wait(tester);
    expect(rife.speedTests.last.arguments['height'], 2160); // what was missing
    await tap(tester, find.text('Skip'));
    expect(rife.speedTests.last.aborted, isTrue);
    await wait(tester);
    expect(rife.speedTests, hasLength(3));
  });

  testWidgets('results of a busy computer are used and not kept', (tester) async {
    await open(tester);
    await wait(tester);
    rife.speedTests.last.finishTest(cpuMs: 9);
    await tester.pumpAndSettle();
    rife.speedTests.last.finishTest(cpuMs: 9);
    await tester.pumpAndSettle();
    expect(find.text('Best for this computer: High quality at 1080p, High quality at 4K'), findsOneWidget);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    await report(tester, _playing());
    await tap(tester, find.byIcon(Icons.insights));
    expect(find.textContaining('The computer was busy'), findsOneWidget);
    expect(store.values['speed'], isNull);
  });

  testWidgets('the details show the times and choose the quality', (tester) async {
    await open(tester, video: _film);
    for (var second = 1; second < 4; second++) {
      await report(
        tester,
        _playing(
          second: second,
          smoothing: const Smoothing(quality: Quality.balanced, meanMs: 4.2, p95Ms: 5, leftOut: 24),
        ),
      );
    }
    expect(find.text('24 → 60 fps  ·  Balanced'), findsOneWidget);
    await tap(tester, find.byIcon(Icons.insights));
    expect(find.text('4.2 ms'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget); // 24 of the 96 new frames of two seconds
    expect(find.text('Now Balanced, to keep up'), findsOneWidget);
    expect(window.shownAt, tester.getRect(find.byType(VideoView)));
    await tap(tester, find.text('Fast'));
    expect(player.smoothed.last, Quality.fast);
    expect(store.values['quality'], 'fast');
    await tap(tester, find.byType(Switch));
    expect(player.smoothed.last, isNull);
    expect(store.values['smooth'], isFalse);
  });

  testWidgets('a screen that shows 120 evenly may have it', (tester) async {
    store.values = {
      'speed': {
        'a AMD 26.10.1 4.25.lite-exits 2026-12-22 0.1.0': {
          for (final lines in ['1080', '2160'])
            lines: {
              'balanced': {'gpu_mean_ms': 2, 'gpu_p95_ms': 3, 'cpu_mean_ms': 1},
              'best': {'gpu_mean_ms': 8, 'gpu_p95_ms': 9, 'cpu_mean_ms': 1},
            },
        },
      },
    };
    await open(tester, video: _film);
    await tap(tester, find.byIcon(Icons.insights));
    await report(tester, _playing(screenRate: 144));
    expect(find.text('120'), findsNothing);
    await report(tester, _playing(screenRate: 119.98));
    expect((player.smoothed.last, player.fps), (Quality.best, 60));
    await tap(tester, find.text('120'));
    expect((player.smoothed.last, player.fps), (Quality.balanced, 120)); // a new frame has half the time
    await report(tester, _playing());
    expect(player.fps, 60);
  });

  testWidgets('without the filter the video plays as it is, and the reason is shown', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing());
    player.status!.addError(const PlayerException('not_smooth', 'No attribute rifecpp'));
    await tester.pumpAndSettle();
    expect(find.text('No new frames are made'), findsOneWidget);
    expect(find.byType(VideoView), findsOneWidget);
    await tap(tester, find.byIcon(Icons.insights));
    expect(find.text('No attribute rifecpp'), findsOneWidget);
  });

  for (final language in ['en', 'zh']) {
    testWidgets('the player fits a small window in $language', (tester) async {
      tester.platformDispatcher.localesTestValue = [Locale(language)];
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await open(tester, video: _film, size: const Size(600, 480));
      await tap(tester, find.byIcon(Icons.insights));
      await report(tester, _playing(smoothing: const Smoothing(quality: Quality.balanced, meanMs: 14.2, p95Ms: 15)));
      expect(tester.takeException(), isNull);
    });
  }
}
