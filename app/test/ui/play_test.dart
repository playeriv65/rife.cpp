import 'package:flutter/gestures.dart' hide Drag;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/app_window.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/player/parts.dart';
import 'package:rife_panel/src/ui/player/video_view.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

const _film = '/v/a.mkv';

PlayerStatus _playing({
  String address = _film,
  int height = 1080,
  bool fullScreen = false,
  bool paused = false,
  int second = 1,
  double sourceFps = 24,
  Screen screen = const Screen(width: 3840, height: 2160, rate: 60),
  Smoothing? smoothing,
  bool enough = false,
  double? shown,
  Media media = const Media(),
}) => PlayerStatus(
  address: address,
  title: 'a film',
  screen: screen,
  width: height * 16 ~/ 9,
  height: height,
  position: Duration(seconds: second),
  sourceFps: sourceFps,
  fps: smoothing == null ? sourceFps : 60,
  fullScreen: fullScreen,
  paused: paused,
  smoothing: smoothing,
  enough: enough,
  shown: shown,
  duration: const Duration(minutes: 10),
  media: media,
);

/// New frames as the plugin reports them.
Smoothing _made(Quality quality, {int leftOut = 0}) =>
    Smoothing(quality: quality, meanMs: 4.2, p95Ms: 5, leftOut: leftOut);

/// What the speed test found earlier: the best quality fits at 60 frames per second.
Json _known() => {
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

  Future<void> open(WidgetTester tester, {String? video, String? demo, Size size = const Size(1200, 720)}) async {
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
        demo: demo,
      ),
    );
    await tester.pumpAndSettle();
    if (video == null) {
      await tester.tap(find.byIcon(Icons.play_circle_outline));
      await tester.pumpAndSettle();
    }
  }

  Future<void> report(WidgetTester tester, PlayerStatus status) async {
    player.status!.add(status);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// The button that has the state of the new frames opens everything about them.
  Future<void> openSmooth(WidgetTester tester) => tap(tester, find.byIcon(Icons.auto_awesome_motion));
  final smoothSwitch = find.byType(Switch).first;

  testWidgets('a chosen file plays, and the picture is where the page has room', (tester) async {
    await open(tester);
    expect(player.starts, 0);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    expect(player.opened.single.address, _film);
    await report(tester, _playing());
    expect(window.shownAt, tester.getRect(find.byType(VideoView)));
    expect(window.title, 'a film – RIFE Kit');
    expect(window.dark, isTrue);

    await tap(tester, find.text('Tools'));
    expect(window.dark, isFalse);
    expect(window.shownAt, isNull);
    expect(player.commands.last, ['set_property', 'pause', true]);
  });

  testWidgets('the language can be another one than that of the system', (tester) async {
    await open(tester);
    await tap(tester, find.text('Settings'));
    await tap(tester, find.text('中文'));
    await tap(tester, find.text('播放器'));
    expect(find.text('打开文件'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await open(tester, video: _film);
    expect(player.language, 'zh');
    expect(find.text('正在打开…'), findsOneWidget);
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
    expect(window.shownAt, Offset.zero & const Size(1200, 720));
    expect(find.byType(NavigationRail), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle(const Duration(milliseconds: 20));
    expect(find.text('Smooth motion off'), findsOneWidget);
    expect(player.smoothed.last, isNull);
  });

  testWidgets('a click pauses, two make full screen, the wheel is the volume', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing());
    final middle = tester.getCenter(find.byType(VideoView));
    player.commands.clear();
    await tester.tapAt(middle);
    await tester.pump(kDoubleTapTimeout);
    expect(player.commands, [
      ['cycle', 'pause'],
    ]);
    player.commands.clear();
    await tester.tapAt(middle);
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(middle);
    await tester.pump(kDoubleTapTimeout);
    expect(player.commands, [
      ['cycle', 'fullscreen'],
    ]);
    player.commands.clear();
    await tester.sendEventToBinding(PointerScrollEvent(position: middle, scrollDelta: const Offset(0, -50)));
    await tester.pumpAndSettle();
    expect(player.commands, [
      ['add', 'volume', 2],
    ]);
  });

  testWidgets('the demo plays again and again with the film as it is in the right half', (tester) async {
    await open(tester);
    expect(find.text('Play the demo'), findsNothing); // it is not there
    await tester.pumpWidget(const SizedBox());
    await open(tester, demo: _film);
    await tap(tester, find.text('Play the demo'));
    expect(player.opened.single.address, _film);
    expect(player.loops, isTrue);
    await report(tester, _playing());
    expect(player.compared, [RightHalf.film]);
    // The next video begins without
    files.next = ['/v/b.mkv'];
    await tap(tester, find.byIcon(Icons.video_library_outlined));
    await tap(tester, find.text('Open file'));
    await report(tester, _playing());
    expect(player.compared.last, isNull);
    expect(player.loops, isFalse);
  });

  testWidgets('the comparison has a button and a key, and brings new frames with it', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing());
    final button = find.byIcon(Icons.vertical_split);
    await tap(tester, button);
    expect(player.compared, [RightHalf.film]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    expect(player.compared, [RightHalf.film, null]);
    expect(player.keys, isEmpty);

    await openSmooth(tester);
    await tap(tester, smoothSwitch);
    expect(player.smoothed.last, isNull);
    await tap(tester, button);
    expect(player.smoothed.last, isNotNull);
    expect(store.values['smooth'], isFalse); // as the user wants it for other videos
    await tap(tester, smoothSwitch);
    expect(player.compared.last, isNull);
    expect(player.smoothed.last, isNull);

    await report(tester, _playing(fullScreen: true));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    expect(find.text('New frames on the left, original on the right'), findsOneWidget);
  });

  testWidgets('the demo is also compared with other methods, and no other video', (tester) async {
    await open(tester, demo: _film);
    await tap(tester, find.text('Play the demo'));
    await report(tester, _playing());
    await openSmooth(tester);
    await tap(tester, find.text('MEMC'));
    expect(player.compared, [RightHalf.film, RightHalf.memc]);
    expect(player.smoothed.last?.fps, 60); // as the others were made
    for (final next in [null, RightHalf.film, RightHalf.dis, RightHalf.memc]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      expect(player.compared.last, next);
    }
    await report(tester, _playing(address: '/v/b.mkv'));
    expect(player.compared.last, RightHalf.film);
    expect(find.text('MEMC'), findsNothing);
  });

  testWidgets('says what it is made of, and whose film the demo is', (tester) async {
    await open(tester, demo: _film);
    await tap(tester, find.text('Settings'));
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    await tap(tester, find.text('About'));
    expect(find.text('RIFE Kit'), findsOneWidget);
    expect(find.textContaining('(CC) Blender Foundation | mango.blender.org'), findsOneWidget);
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
    expect(player.smoothed, hasLength(2));
    expect(player.limits.last, Quality.fast);
  });

  Future<void> wait(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('the speed test runs at the first start, and its result is used', (tester) async {
    await open(tester);
    await wait(tester);
    expect(rife.speedTests.single.arguments['height'], 1080);
    expect(find.textContaining('about 20 seconds'), findsOneWidget);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(rife.speedTests.last.arguments['height'], 2160);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(find.text('Best for this computer: High quality at 1080p, High quality at 4K'), findsOneWidget);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    await report(tester, _playing(height: 1440));
    expect(player.limits.last, Quality.high); // 7.9 ms at 1080p and 10.1 at 4K of the 12.5 that it may take

    // The next start of the program knows it
    final speed = (store.values['speed']! as Json).entries.single;
    expect(speed.key, 'a AMD 26.10.1 4.25.lite-exits 2026-12-22 0.1.0');
    expect((speed.value! as Json).keys, ['1080', '2160']);
    await report(tester, _playing(height: 2160));
    await openSmooth(tester);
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
    await openSmooth(tester);
    expect(find.textContaining('The computer was busy'), findsOneWidget);
    expect(store.values['speed'], isNull);
  });

  testWidgets('the details show the times and choose the quality', (tester) async {
    await open(tester, video: _film);
    for (var second = 1; second < 4; second++) {
      await report(tester, _playing(second: second, smoothing: _made(Quality.balanced, leftOut: 24)));
    }
    expect(find.text('24 → 48'), findsOneWidget);
    await tap(tester, find.byIcon(Icons.insights));
    expect(find.text('4.2 of 20.8 ms'), findsOneWidget);
    await report(tester, _playing(second: 4, smoothing: _made(Quality.balanced, leftOut: 24), shown: 60));
    expect(find.text('12 per second'), findsOneWidget); // 24 were left out in two seconds
    await openSmooth(tester);
    expect(find.text('24 → 48 fps  ·  Too slow'), findsOneWidget);
    expect(window.shownAt, tester.getRect(find.byType(VideoView)));
    await tap(tester, find.text('Best quality'));
    expect(find.text('Now Balanced, to keep up'), findsOneWidget);
    expect(player.limits.last, Quality.best); // at once, not step by step
    await tap(tester, find.text('Fast'));
    expect(player.limits.last, Quality.fast);
    expect(player.smoothed, hasLength(1)); // the filter goes on
    expect(store.values['quality'], 'fast');
    await tap(tester, smoothSwitch);
    expect(player.smoothed.last, isNull);
    expect(store.values['smooth'], isFalse);
  });

  testWidgets('the panel says what happens, and never waits for ever', (tester) async {
    await open(tester, video: _film);
    expect(find.text('Opening…'), findsOneWidget);
    await openSmooth(tester);
    await report(tester, _playing());
    expect(find.text('Preparing new frames, the first time takes longer…'), findsOneWidget);
    await report(tester, _playing(smoothing: _made(Quality.high), shown: 59.6));
    expect(find.text('24 → 60 fps  ·  High quality'), findsOneWidget);
    await report(tester, _playing(smoothing: _made(Quality.high), shown: 43.2));
    expect(find.text('24 → 43 fps  ·  Too slow'), findsOneWidget);
    await tap(tester, smoothSwitch);
    await report(tester, _playing());
    expect(find.text('24 fps'), findsOneWidget);
    await tap(tester, smoothSwitch);
    await report(tester, _playing(sourceFps: 60, enough: true));
    expect(find.text('The film already has 60 fps, nothing to add'), findsOneWidget);
    await report(tester, const PlayerStatus(address: '/v/a.mp3', position: Duration(seconds: 1)));
    expect(find.text('Sound only, no picture'), findsOneWidget);

    await report(tester, _playing());
    await report(tester, _playing(paused: true));
    await tester.pump(const Duration(minutes: 9));
    expect(
      find.text('Preparing new frames, the first time takes longer…'),
      findsOneWidget,
    ); // nothing is made for a paused video
    await report(tester, _playing());
    expect(player.smoothed.last, isNotNull);
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('New frames took too long to begin, playing without them'), findsOneWidget);
    expect(player.smoothed.last, isNull);
  });

  testWidgets('frames that come late to the screen lower the quality, and at the end the rate', (tester) async {
    const screen = Screen(rate: 144);
    store.values = _known();
    await open(tester, video: _film);
    var second = 0;
    Future<void> play(int seconds, {required double shown, required Quality quality}) async {
      for (var i = 0; i < seconds; i++) {
        await report(tester, _playing(second: ++second, screen: screen, smoothing: _made(quality), shown: shown));
      }
    }

    await play(6, shown: 40, quality: Quality.best);
    expect(player.limits, [Quality.best, Quality.high]);
    await play(20, shown: 60, quality: Quality.high);
    expect(player.limits.last, Quality.high);
    expect(player.smoothed.last!.fps, isNull);
    await play(5, shown: 40, quality: Quality.fastest);
    expect(player.smoothed.last!.fps, 48);
  });

  testWidgets('before the speed test playback begins fast, and rises while every frame comes in time', (tester) async {
    await open(tester, video: _film);
    var second = 0;
    Future<void> play(int seconds, {double shown = 60}) async {
      for (var i = 0; i < seconds; i++) {
        final quality = player.limits.last!;
        await report(tester, _playing(second: ++second, smoothing: _made(quality), shown: shown));
      }
    }

    await play(1);
    expect(player.limits.last, Quality.fast);
    await play(12);
    expect(player.limits.last, Quality.balanced);
    await play(12);
    expect(player.limits.last, Quality.high);
    await play(5, shown: 40); // that was too much
    expect(player.limits.last, Quality.balanced);
    await play(60);
    expect(player.limits.last, Quality.balanced);
  });

  group('the models', () {
    Future<void> show(WidgetTester tester) => tap(tester, find.text('Settings'));
    Finder button(String model, String text) => find.descendant(
      of: find.ancestor(of: find.text(model), matching: find.byType(Card)),
      matching: find.text(text),
    );

    testWidgets('are listed with what can be done, and only their page asks GitHub', (tester) async {
      await open(tester);
      expect(rife.asked, 0);
      await show(tester);
      expect(rife.asked, 1);
      expect(find.text('2026-12-22  ·  11 MB  ·  Built in'), findsOneWidget);
      expect(find.text('2027-01-01  ·  12 MB  ·  Not downloaded'), findsOneWidget);
      expect(find.text('2027-02-01  ·  30 MB  ·  Needs RIFE Kit 0.2.0'), findsOneWidget);
      expect(find.text('Sharper.'), findsOneWidget);
      const exits = 'RIFE 4.25 lite', nightly = 'RIFE nightly, unfinished';
      expect(button(exits, 'In use'), findsOneWidget);
      expect(button(exits, 'Remove'), findsNothing);
      expect(button(nightly, 'Use'), findsOneWidget);
      expect(button(nightly, 'Remove'), findsOneWidget);
      expect(button('New', 'Download'), findsOneWidget);
      expect(button('Later', 'Download'), findsNothing);
    });

    testWidgets('without a network those on this computer can be used', (tester) async {
      rife
        ..offline = true
        ..offered = [];
      await open(tester);
      await show(tester);
      expect(find.textContaining('GitHub cannot be reached'), findsOneWidget);
      expect(find.text('Use'), findsOneWidget);
    });

    testWidgets('one is downloaded, stopped, and removed', (tester) async {
      await open(tester);
      await show(tester);
      await tap(tester, button('New', 'Download'));
      expect(rife.runs.last.action, 'model.download');
      expect(rife.runs.last.arguments, {'model': 'new'});
      rife.runs.last.onProgress!((fraction: 0.25, remaining: null));
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.25);
      await tap(tester, button('New', 'Cancel'));
      expect(rife.runs.last.aborted, isTrue);

      await tap(tester, button('New', 'Download'));
      rife.runs.last.fail('no_connection');
      await tester.pumpAndSettle();
      expect(find.textContaining('Check the connection'), findsOneWidget);
      await tap(tester, button('New', 'Download'));
      rife.models = [
        ...rife.models,
        {...rife.offered.removeAt(0), 'state': 'installed', 'removable': true, 'file': '/u/new.gguf'},
      ];
      rife.runs.last.done();
      await tester.pumpAndSettle();
      expect(find.textContaining('Check the connection'), findsNothing);
      await tap(tester, button('New', 'Use'));
      expect(button('New', 'In use'), findsOneWidget);
      expect(store.values['model'], 'new');

      await tap(tester, button('New', 'Remove'));
      expect(rife.runs.last.action, 'model.remove');
      rife.models.removeLast();
      rife.runs.last.done();
      await tester.pumpAndSettle();
      expect(button('RIFE 4.25 lite', 'In use'), findsOneWidget);
    });

    testWidgets('the chosen one goes to the player and is tested', (tester) async {
      store.values = _known();
      await open(tester);
      await wait(tester);
      expect(rife.speedTests, isEmpty);
      await show(tester);
      await tap(tester, find.text('Use'));
      expect(rife.speedTests.single.arguments['model'], 'nightly');
      rife.speedTests.last.finishTest();
      await tester.pumpAndSettle();
      rife.speedTests.last.finishTest();
      await tester.pumpAndSettle();
      expect((store.values['speed']! as Json).keys.last, 'a AMD 26.10.1 nightly 2026-12-22 0.1.0');

      await tap(tester, find.text('Player'));
      files.next = [_film];
      await tap(tester, find.text('Open file'));
      await report(tester, _playing());
      expect(player.smoothed.single!.model, '/u/nightly.gguf');
      await show(tester);
      await tap(tester, find.text('Use')); // while a video is open: the player changes, and nothing is tested beside it
      expect(player.smoothed.map((made) => made?.model), ['/u/nightly.gguf', null, '/m/exits.gguf']);
      expect(rife.speedTests, hasLength(2));
    });

    testWidgets('a test that another choice ends leaves no results', (tester) async {
      await open(tester);
      await wait(tester);
      await show(tester);
      await tap(tester, find.text('Use'));
      expect(rife.speedTests.map((test) => (test.arguments['model'], test.aborted)), [
        ('4.25.lite-exits', true),
        ('nightly', false),
      ]);
      expect(store.values['speed'], isNull);
    });
  });

  testWidgets('while the window is dragged the GPU draws it first', (tester) async {
    store.values = _known();
    await open(tester, video: _film);
    await report(tester, _playing());
    window.dragged.add(Drag.size);
    expect(player.limits, [Quality.best, null]);
    window.dragged.add(Drag.none);
    expect((player.limits.last, player.gap), (Quality.best, 0));
    window.dragged.add(Drag.move);
    expect((player.limits.last, player.gap), (Quality.best, 0.4));
  });

  testWidgets('a screen that shows 120 evenly may have it', (tester) async {
    store.values = _known();
    await open(tester, video: _film);
    await openSmooth(tester);
    await report(tester, _playing(screen: const Screen(rate: 144)));
    expect(find.text('120'), findsNothing);
    await report(tester, _playing(screen: const Screen(rate: 119.98)));
    expect((player.limits.last, player.smoothed.last!.fps), (Quality.best, null));
    await tap(tester, find.text('120'));
    expect((player.limits.last, player.smoothed.last!.fps), (Quality.balanced, 120)); // a new frame has half the time
    await report(tester, _playing());
    expect(player.smoothed.last!.fps, isNull);
  });

  testWidgets('without the filter the video plays as it is, and the reason is shown', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing());
    player.status!.addError(const PlayerException('not_smooth', 'No attribute rifecpp'));
    await openSmooth(tester);
    expect(find.text('New frames failed, playing without them'), findsOneWidget);
    expect(player.smoothed.last, isNull);
    expect(find.byType(VideoView), findsOneWidget);
    expect(find.text('No attribute rifecpp'), findsOneWidget);
  });

  const everything = Media(
    sound: [
      Track(id: 1, title: 'Stereo', language: 'eng', codec: 'aac', selected: true),
      Track(id: 2, language: 'ger'),
    ],
    subtitles: [
      Track(id: 1, title: 'A long title of subtitles for people who hear nothing', language: 'eng', selected: true),
    ],
    chapters: [Chapter('Prologue', Duration.zero), Chapter('', Duration(minutes: 5))],
    entries: [Entry(_film, current: true), Entry('/v/b.mkv')],
    codec: 'h264',
  );

  for (final language in ['en', 'zh']) {
    for (final size in const [Size(1600, 900), Size(960, 640), Size(700, 500), Size(480, 270)]) {
      testWidgets('every panel fits a window of ${size.width.round()} in $language', (tester) async {
        tester.platformDispatcher.localesTestValue = [Locale(language)];
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await open(tester, video: _film, size: size);
        await report(
          tester,
          _playing(
            fullScreen: size.width == 480,
            smoothing: const Smoothing(quality: Quality.balanced, meanMs: 14.2, p95Ms: 15),
            media: everything,
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pumpAndSettle();
        final seen = <String>{};
        for (final icon in const [
          Icons.video_library_outlined,
          Icons.keyboard_outlined,
          Icons.auto_awesome_motion,
          Icons.toc,
          Icons.subtitles_outlined,
          Icons.music_note_outlined,
          Icons.speed,
          Icons.aspect_ratio,
          Icons.more_horiz,
        ]) {
          if (find.byIcon(icon).evaluate().isEmpty) continue;
          await tap(tester, find.byIcon(icon).last);
          expect(tester.takeException(), isNull, reason: '$icon');
          final list = find.byType(ListView);
          expect(list, findsOneWidget, reason: '$icon');
          for (var i = 0; i < 24; i++) {
            seen.addAll(tester.widgetList<Heading>(find.byType(Heading)).map((heading) => heading.text));
            seen.addAll(tester.widgetList<Amount>(find.byType(Amount)).map((amount) => amount.label));
            await tester.drag(list, const Offset(0, -150), warnIfMissed: false);
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: '$icon');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        // Two clicks away in every size: the button, or the one of what has no room, and the control
        final l10n = lookupL10n(Locale(language));
        expect(
          seen,
          containsAll([
            l10n.quality,
            l10n.halves,
            l10n.speed,
            l10n.repeat,
            l10n.soundDelay,
            l10n.subtitleDelay,
            l10n.aspect,
            l10n.rotation,
            l10n.screenshot,
          ]),
        );
      });
    }
  }

  testWidgets('what was played is on the first page and goes on', (tester) async {
    store.values = {
      'recent': [
        {'address': '/v/seen.mkv', 'title': 'Seen before', 'position': 90, 'duration': 600},
      ],
    };
    await open(tester);
    await tap(tester, find.text('Seen before'));
    expect(player.opened.single, (address: '/v/seen.mkv', start: null)); // mpv knows where
  });

  testWidgets('higher subtitles move the slider to the right', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing());
    await tap(tester, find.byIcon(Icons.subtitles_outlined));
    expect(find.text('0%'), findsOneWidget);
    await tap(tester, find.byIcon(Icons.add).last);
    expect(find.text('1%'), findsOneWidget);
  });

  testWidgets('a panel sets the player and leaves the film running', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing(media: everything));
    player.commands.clear();
    await tap(tester, find.byIcon(Icons.music_note_outlined));
    await tap(tester, find.text('Deutsch'));
    await tap(tester, find.byIcon(Icons.subtitles_outlined).last);
    await tap(tester, find.text('Off'));
    expect(player.commands.where((command) => const ['aid', 'sid', 'pause'].contains(command[1])), [
      ['set_property', 'aid', 2],
      ['set_property', 'sid', 'no'],
    ]);
  });
}
