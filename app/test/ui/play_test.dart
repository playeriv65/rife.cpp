import 'package:flutter/gestures.dart' hide Drag;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/app_window.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/controls.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/player/menu.dart';
import 'package:rife_panel/src/ui/player/on_picture.dart';
import 'package:rife_panel/src/ui/player/panels.dart';
import 'package:rife_panel/src/ui/player/parts.dart';
import 'package:rife_panel/src/ui/player/play_page.dart';
import 'package:rife_panel/src/ui/player/video_view.dart';

import '../support/contract.dart' as contract;
import '../support/memory_comparisons.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

const _film = '/v/a.mkv', _demo = '/kit/demo.mp4';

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
  bool settled = true,
  ({double page, double gpu})? lateBecause,
  ({double ms, bool ownThread})? behind,
  Media media = const Media(),
  Duration? position,
  bool ended = false,
}) => PlayerStatus(
  ended: ended,
  address: address,
  title: 'a film',
  screen: screen,
  width: height * 16 ~/ 9,
  height: height,
  position: position ?? Duration(seconds: second),
  sourceFps: sourceFps,
  fps: smoothing == null ? sourceFps : 60,
  fullScreen: fullScreen,
  paused: paused,
  smoothing: smoothing,
  enough: enough,
  shown: shown,
  settled: settled,
  lateBecause: lateBecause,
  behind: behind,
  duration: const Duration(minutes: 10),
  media: media,
);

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

/// New frames as the plugin reports them.
Smoothing _made(String level, {int leftOut = 0, double ms = 4.2}) =>
    Smoothing(level: level, meanMs: ms, p95Ms: ms, leftOut: leftOut);

/// What the speed test found earlier.
Json _known() => {
  'speed': {'a AMD 26.10.1 rife-4.25-lite-enhanced 2026-12-22 0.1.0': contract.presets()},
};

void main() {
  late PinnedFiles files;
  late MemoryPlayer player;
  late MemoryWindow window;
  late MemoryRife rife;
  late MemoryStore store;
  late MemoryComparisons comparisons;
  setUpAll(loadRoboto);
  setUp(() {
    files = PinnedFiles();
    player = MemoryPlayer();
    window = MemoryWindow();
    rife = MemoryRife();
    store = MemoryStore();
    comparisons = MemoryComparisons();
  });

  Future<void> open(WidgetTester tester, {String? video, bool demo = false, Size size = const Size(1200, 720)}) async {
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
        demo: demo ? (address: _demo, version: '1') : null,
        comparisons: comparisons,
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

  Future<void> rightClick(WidgetTester tester, Offset at) async {
    await tester.tapAt(at, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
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

    await tap(tester, find.byIcon(Icons.arrow_back));
    expect(player.commands.last, ['stop']);
    await report(tester, const PlayerStatus());
    expect(window.shownAt, isNull);
    await tap(tester, find.text('Tools'));
    expect(window.dark, isFalse);
  });

  testWidgets('a film has the whole window, and stays where it is while controls and panels come and go', (
    tester,
  ) async {
    await open(tester);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    await report(tester, _playing(media: everything));
    final whole = Offset.zero & Size(1200, 720);
    expect(window.shownAt, whole);
    expect(find.byType(NavigationRail), findsNothing);
    player.commands.clear();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fullscreen), findsNothing);
    expect(window.shownAt, whole);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    for (final icon in [Icons.aspect_ratio, Icons.subtitles_outlined, Icons.speed]) {
      await tap(tester, find.byIcon(icon).last);
      expect(window.shownAt, whole);
    }
    expect(player.commands.where((command) => '$command'.contains('margin')), isEmpty);
  });

  testWidgets('the panel for subtitles leaves the place of the subtitles free', (tester) async {
    for (final size in const [Size(1360, 768), Size(960, 540)]) {
      await open(tester, video: _film, size: size);
      await report(tester, _playing(media: everything));
      await tap(tester, find.byIcon(Icons.subtitles_outlined).last);
      expect(tester.getRect(find.byType(PanelCard)).bottom, lessThan(size.height * 0.72), reason: '$size');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the language can be another one than that of the system', (tester) async {
    await open(tester);
    await tap(tester, find.text('Settings'));
    await tap(tester, find.text('中文'));
    await tap(tester, find.text('播放器').first);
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

  testWidgets('a narrow window keeps its sidebar, and the page stays when a film takes the window', (tester) async {
    await open(tester, size: const Size(560, 720));
    expect(find.byType(NavigationRail), findsWidgets);
    expect(find.byType(NavigationBar), findsNothing);
    final page = tester.element(find.byType(PlayPage));
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    await report(tester, _playing());
    expect(find.byType(NavigationRail), findsNothing);
    expect(tester.element(find.byType(PlayPage)), same(page));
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
    await tester.pump();
    expect(player.commands, [
      ['cycle', 'pause'],
    ], reason: 'a click does not wait for a second one');
    await tester.pump(kDoubleTapTimeout);
    player.commands.clear();
    await tester.tapAt(middle);
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(middle);
    await tester.pump(kDoubleTapTimeout);
    expect(player.commands, [
      ['cycle', 'pause'],
      ['set_property', 'pause', false], // as it was
      ['cycle', 'fullscreen'],
    ]);
    player.commands.clear();
    await tester.sendEventToBinding(PointerScrollEvent(position: middle, scrollDelta: const Offset(0, -50)));
    await tester.pumpAndSettle();
    expect(player.commands, [
      ['add', 'volume', 2],
    ]);
  });

  group('the demo in two halves', () {
    final entry = find.text('Play the demo'), halves = find.byIcon(Icons.vertical_split);
    Future<void> play(WidgetTester tester, {bool ended = false}) => report(
      tester,
      _playing(
        address: player.opened.last.address,
        height: 856,
        sourceFps: 60,
        position: player.position.value,
        ended: ended,
      ),
    );
    setUp(() {
      rife.probe = {'width': 1920, 'height': 856, 'fps': 24.0, 'duration_s': 10.0};
      store.values = _known();
    });

    Future<PendingRun> choose(WidgetTester tester, Finder choice) async {
      await tester.tap(choice);
      await tester.pump();
      await tester.pump();
      return rife.runs.last;
    }

    /// So much of it is computed after so many seconds.
    Future<void> compute(WidgetTester tester, double fraction, double after) async {
      final remaining = Duration(microseconds: (1e6 * after * (1 / fraction - 1)).round());
      rife.runs.last.onProgress!((fraction: fraction, remaining: remaining));
      await tester.pump();
      await tester.pump();
    }

    Future<String> finish(WidgetTester tester) async {
      final output = rife.runs.last.arguments['output']! as String;
      comparisons.there.add(output);
      rife.runs.last.finish(output);
      await tester.pumpAndSettle();
      return output;
    }

    testWidgets('plays while a fast computer computes it, and from then on as it is', (tester) async {
      await open(tester);
      expect(entry, findsNothing); // the demo is not there
      await tester.pumpWidget(const SizedBox());
      await open(tester, demo: true);
      final run = await choose(tester, entry);
      expect((run.action, run.replace), ('video.compare', true));
      expect(run.arguments, containsPair('input', _demo));
      expect(run.arguments, containsPair('right', 'film'));
      expect(run.arguments, containsPair('level', '720/3')); // that of the preset, on this GPU
      expect(find.textContaining('720 lines, 4 blocks'), findsOneWidget);
      await compute(tester, 0.1, 0.5); // too early to know
      expect(player.opened, isEmpty);
      await compute(tester, 0.2, 1);
      final output = run.arguments['output']! as String;
      expect(player.opened.single, (address: '$output.part', start: Duration.zero));
      expect((player.loops, player.grows), (false, const Duration(seconds: 10)));
      await play(tester);
      expect(player.smoothed.nonNulls, isEmpty);
      expect(find.text('Original'), findsNWidgets(2));
      expect(find.textContaining('720 lines, 4 blocks'), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome_motion), findsNothing);

      // It is whole before the film is at its end, and is played on to there
      await compute(tester, 1, 5);
      player.position.value = const Duration(seconds: 3);
      await finish(tester);
      expect(player.opened, hasLength(1));
      player.position.value = const Duration(seconds: 10);
      await play(tester, ended: true);
      expect(player.opened.last, (address: output, start: Duration.zero));
      expect((player.loops, player.grows), (true, null));
      await tester.pumpAndSettle();

      // The next time it is there; a film that is opened then has new frames and no halves
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      player.status!.add(const PlayerStatus());
      await tester.pumpAndSettle();
      expect(store.values['recent'], isNull);
      await tap(tester, entry);
      expect(rife.runs, hasLength(1));
      expect(player.opened.last.address, output);
      files.next = [_film];
      await tap(tester, find.byIcon(Icons.video_library_outlined));
      await tap(tester, find.text('Open file'));
      await report(tester, _playing());
      expect(player.smoothed.last, isNotNull);
      expect(player.loops, isFalse);
      expect(halves, findsNothing);
    });

    testWidgets('waits on a slow computer, says so and plays from the beginning', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      expect(find.textContaining('Computed once'), findsOneWidget);
      await compute(tester, 0.05, 1.2); // kernels come first
      expect(find.textContaining('This device is too slow'), findsNothing);
      await compute(tester, 0.1, 2.2);
      expect(find.textContaining('This device is too slow'), findsOneWidget);
      expect(find.text('0:19 left'), findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.1);
      await compute(tester, 0.9, 6); // for this one it stays so
      expect(player.opened, isEmpty);
      final output = await finish(tester);
      expect(player.opened.single, (address: output, start: Duration.zero));
      expect(player.loops, isTrue);
    });

    testWidgets('shows how far it is until the player has the film', (tester) async {
      player.fast = false;
      await open(tester, demo: true);
      await choose(tester, entry);
      await compute(tester, 0.2, 1);
      expect(player.opened, hasLength(1));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('720 lines, 4 blocks'), findsOneWidget);
      await play(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(halves, findsOneWidget);
    });

    testWidgets('can be cancelled while the player opens it', (tester) async {
      player.fast = false;
      await open(tester, demo: true);
      final run = await choose(tester, entry);
      await compute(tester, 0.2, 1);
      await tap(tester, find.text('Cancel'));
      expect(run.aborted, isTrue);
      expect(player.opened.last, (address: _demo, start: Duration.zero));
    });

    testWidgets('stops once when the computing falls behind', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      await compute(tester, 0.2, 1);
      await play(tester);
      player.position.value = const Duration(seconds: 1);
      await compute(tester, 0.21, 2); // something else needs the computer
      player.position.value = const Duration(milliseconds: 1700);
      await tester.pump();
      expect(player.commands, contains(equals(['set_property', 'pause', true])));
      expect(find.textContaining('This device is too slow'), findsOneWidget);
      await compute(tester, 0.9, 5);
      expect(player.opened, hasLength(1));
      final output = await finish(tester);
      expect(player.opened.last, (address: output, start: Duration.zero));
    });

    testWidgets('waits when the player cannot play a file that is not whole', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      await compute(tester, 0.2, 1);
      player.status!.addError(const PlayerException('unplayable', ''));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final output = await finish(tester);
      expect(player.opened.last, (address: output, start: Duration.zero));
    });

    testWidgets('does not call a computer slow because somebody goes forward in the film', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      await compute(tester, 0.2, 1);
      await play(tester);
      player.position.value = const Duration(seconds: 7);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('This device is too slow'), findsNothing);
    });

    testWidgets('waits where a file can only be played when it is whole', (tester) async {
      comparisons.shows = false;
      await open(tester, demo: true);
      await choose(tester, entry);
      await compute(tester, 0.2, 1);
      await compute(tester, 0.5, 2.5);
      expect(player.opened, isEmpty);
      expect(find.textContaining('This device is too slow'), findsNothing);
      await finish(tester);
      expect(player.opened, hasLength(1));
    });

    testWidgets('changes to another method, level or none, on from the same moment if it is there', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      final film = await finish(tester);
      await play(tester);
      const moment = Duration(seconds: 4);
      player.position.value = moment;
      await tap(tester, halves);
      var run = await choose(tester, find.text('MEMC'));
      expect((run.arguments['right'], run.arguments['level']), ('memc', '720/3'));
      await compute(tester, 0.2, 1);
      expect(player.opened.last.start, Duration.zero); // nothing else is there yet
      await play(tester);
      expect(find.text('MEMC (built from published papers)'), findsOneWidget);

      // A third one while that is computed: it is given up
      await tap(tester, halves);
      final given = run;
      run = await choose(tester, find.text('Smooth'));
      expect(given.aborted, isTrue);
      expect((run.arguments['right'], run.arguments['level']), ('memc', '360/3'));
      await finish(tester);
      await play(tester);

      player.position.value = moment;
      await tap(tester, halves);
      await tap(tester, find.text('Off'));
      expect(player.opened.last, (address: _demo, start: moment));
      expect(player.loops, isTrue);
      await play(tester);
      expect(player.smoothed.last, isNotNull);
      expect(find.byIcon(Icons.auto_awesome_motion), findsOneWidget);
      expect(find.textContaining('MEMC ('), findsNothing);

      final runs = rife.runs.length;
      await choose(tester, find.text('Original')); // the panel stays
      expect(rife.runs, hasLength(runs + 1)); // of the level that was chosen last
      await finish(tester);
      await play(tester);
      player.position.value = moment;
      await tap(tester, halves);
      await tap(tester, find.text('Balanced'));
      expect(rife.runs, hasLength(runs + 1));
      expect(player.opened.last, (address: film, start: moment));
    });

    testWidgets('can be cancelled: what was there before is there again, or the demo as it is', (tester) async {
      await open(tester, demo: true);
      final run = await choose(tester, entry);
      await tap(tester, find.text('Cancel'));
      expect(run.aborted, isTrue);
      expect(player.opened.last, (address: _demo, start: Duration.zero));
      await play(tester);
      await tap(tester, halves);
      await choose(tester, find.text('Original'));
      await finish(tester);
      await play(tester);

      await tap(tester, halves);
      await choose(tester, find.text('DIS'));
      expect(player.commands, contains(equals(['set_property', 'pause', true])));
      player.commands.clear();
      final opened = player.opened.length;
      await tap(tester, find.text('Cancel'));
      expect(player.opened, hasLength(opened));
      expect(player.commands, [
        ['set_property', 'pause', false],
      ]);
      expect(find.text('Original'), findsWidgets);

      // One that played before it was whole is not there again
      await tap(tester, halves);
      await choose(tester, find.text('DIS'));
      await compute(tester, 0.2, 1);
      await play(tester);
      await tap(tester, halves);
      await choose(tester, find.text('MEMC'));
      await tap(tester, find.text('Cancel'));
      expect(player.opened.last.address, _demo);
    });

    testWidgets('makes new frames for the next film, and not for the one that plays until then', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      final film = await finish(tester);
      await play(tester);
      player.fast = false;
      await tap(tester, halves);
      await tap(tester, find.text('Off'));
      expect(player.opened.last.address, _demo);
      await report(tester, _playing(address: film, height: 856, sourceFps: 60));
      expect(player.smoothed.nonNulls, isEmpty);
      await play(tester);
      expect(player.smoothed.last, isNotNull);
    });

    testWidgets('ends the computing when the film is closed', (tester) async {
      await open(tester, demo: true);
      final run = await choose(tester, entry);
      await compute(tester, 0.2, 1);
      await play(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      player.status!.add(const PlayerStatus());
      await tester.pumpAndSettle();
      expect(run.aborted, isTrue);
      expect(entry, findsOneWidget);
      expect(player.opened, hasLength(1));
    });

    testWidgets('says why there is none, and tries it again', (tester) async {
      await open(tester, demo: true);
      await choose(tester, entry);
      rife.runs.last.fail('disk_full');
      await tester.pumpAndSettle();
      expect(find.text(lookupL10n(const Locale('en')).errorDiskFull), findsOneWidget);
      await choose(tester, find.text('Try again'));
      expect(rife.runs, hasLength(2));
      expect(rife.runs.last.arguments, rife.runs.first.arguments);
    });
  });

  testWidgets('says what it is made of, and whose film the demo is', (tester) async {
    await open(tester, demo: true);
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
    expect(player.limits.last, 'max-480/3');
  });

  Future<void> wait(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('the speed test runs at the first start, and its result is used', (tester) async {
    await open(tester);
    await wait(tester);
    expect(rife.speedTests.single.arguments, {'model': 'rife-4.25-lite-enhanced'});
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    await report(tester, _playing(height: 1440));
    expect(player.limits.last, 'max-720/3'); // balanced: 6.6 ms of the 9.4 that it may take

    // The next start of the program knows it
    final speed = (store.values['speed']! as Json).entries.single;
    expect(speed.key, 'a AMD 26.10.1 rife-4.25-lite-enhanced 2026-12-22 0.1.0');
    expect((speed.value! as Json).keys, ['sizes', 'device', 'processor', 'rates', 'at']);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await wait(tester);
    expect(rife.speedTests, hasLength(2));
    expect(rife.speedTests.last.arguments['extent'], 'brief');
  });

  testWidgets('a video ends the speed test until the next start', (tester) async {
    await open(tester);
    await wait(tester);
    files.next = [_film];
    await tap(tester, find.text('Open file'));
    expect(rife.speedTests.last.aborted, isTrue);
    await report(tester, _playing(paused: true));
    await wait(tester);
    expect(rife.speedTests, hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await open(tester, video: _film);
    await report(tester, _playing());
    await wait(tester);
    expect(rife.speedTests, hasLength(1)); // it was started with a video
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await wait(tester);
    expect(rife.speedTests, hasLength(2));
  });

  for (final (cpuMs, settled) in [(9.0, true), (0.8, false)]) {
    testWidgets('results of a busy ${settled ? 'computer are used and not' : 'GPU are used and'} kept', (tester) async {
      await open(tester);
      await wait(tester);
      rife.speedTests.last.finishTest(cpuMs: cpuMs, settled: settled);
      await tester.pumpAndSettle();
      files.next = [_film];
      await tap(tester, find.text('Open file'));
      await report(tester, _playing());
      await openSmooth(tester);
      expect(find.textContaining('The device was busy'), findsOneWidget);
      expect((store.values['speed'] as Json?)?.values.nonNulls ?? const [], hasLength(settled ? 0 : 1));
    });
  }

  testWidgets('the details show the times and choose a level by hand', (tester) async {
    await open(tester, video: _film);
    for (var second = 1; second < 4; second++) {
      await report(tester, _playing(second: second, smoothing: _made('720/3', leftOut: 24)));
    }
    expect(find.text('24 → 48'), findsOneWidget);
    await tap(tester, find.byIcon(Icons.insights));
    expect(find.text('4.2 of 20.8 ms'), findsOneWidget);
    await report(tester, _playing(second: 4, smoothing: _made('720/3', leftOut: 24), shown: 60));
    expect(find.text('12 per second'), findsOneWidget); // 24 were left out in two seconds
    await openSmooth(tester);
    expect(find.text('24 → 48 fps  ·  Too slow'), findsOneWidget);
    expect(window.shownAt, tester.getRect(find.byType(VideoView)));
    await tap(tester, find.text('By hand'));
    await tap(tester, find.text('All lines, 5 blocks'));
    expect(player.limits.last, 'all/4'); // at once, not step by step, and nothing takes it back
    expect(find.textContaining('This level takes longer'), findsOneWidget);
    for (var second = 5; second < 30; second++) {
      await report(tester, _playing(second: second, smoothing: _made('all/4', leftOut: 24), shown: 30));
    }
    expect(player.limits.last, 'all/4');
    expect(player.smoothed.single!.fps, isNull);
    expect(find.textContaining('to keep up'), findsNothing);
    expect(store.values['level'], 'all/4');
    await tap(tester, find.text('Smooth'));
    expect(player.limits.last, 'max-360/3');
    expect(player.smoothed, hasLength(1)); // the filter goes on
    expect(store.values['level'], 'smooth');
    await tap(tester, smoothSwitch);
    expect(player.smoothed.last, isNull);
    expect(store.values['smooth'], isFalse);
  });

  testWidgets('the presets say which level they are here, and that by hand is every level', (tester) async {
    store.values = _known();
    await open(tester, video: _film);
    await openSmooth(tester);
    await report(tester, _playing(smoothing: _made('720/3')));
    expect(player.limits.last, 'max-720/3'); // balanced, where nobody has chosen
    expect(find.text('720 lines, 4 blocks  ·  3.6 ms'), findsOneWidget);
    expect(find.text('720 lines, 5 blocks  ·  6.6 ms'), findsOneWidget);
    expect(find.textContaining('Same as'), findsNothing);
    await tap(tester, find.text('By hand'));
    for (final level in ['360 lines, 4 blocks', '480 lines, 4 blocks', '720 lines, 5 blocks', 'All lines, 5 blocks']) {
      expect(find.widgetWithText(Choice, level), findsWidgets);
    }
    expect(find.text('2.2 ms'), findsOneWidget);

    await report(tester, _playing(height: 2160, second: 2, smoothing: _made('480/3')));
    expect(find.textContaining('Same as Balanced', findRichText: true), findsOneWidget); // quality has no better one
    expect(find.text('Too slow'), findsNWidgets(2)); // 24.5 ms of 20.8 for 1080/4, so all lines are too
  });

  testWidgets('the panel says what happens, and never waits for ever', (tester) async {
    await open(tester, video: _film);
    expect(find.text('Opening…'), findsOneWidget);
    await openSmooth(tester);
    await report(tester, _playing());
    final preparing = find.text('Preparing new frames'); // in the panel and on its button
    expect(preparing, findsNWidgets(2));
    await report(tester, _playing(smoothing: _made('720/4'), shown: 59.6));
    expect(find.text('24 → 60 fps  ·  720 lines, 5 blocks'), findsOneWidget);
    await report(tester, _playing(smoothing: _made('720/4'), shown: 43.2));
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
    expect(preparing, findsNWidgets(2)); // nothing is made for a paused video
    await report(tester, _playing());
    expect(player.smoothed.last, isNotNull);
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('New frames took too long to begin, playing without them'), findsOneWidget);
    expect(player.smoothed.last, isNull);
  });

  testWidgets('frames that come late to the screen lower the level, and at the end the rate', (tester) async {
    const screen = Screen(rate: 144);
    store.values = {..._known(), 'level': 'quality'};
    await open(tester, video: _film);
    var second = 0;
    Future<void> play(int seconds, {required double shown, required String level}) async {
      for (var i = 0; i < seconds; i++) {
        await report(tester, _playing(second: ++second, screen: screen, smoothing: _made(level), shown: shown));
      }
    }

    await play(6, shown: 40, level: '720/4');
    expect(player.limits, ['max-720/4', 'max-720/3']);
    await play(20, shown: 60, level: '720/3');
    expect(player.limits.last, 'max-720/3');
    expect(player.smoothed.last!.fps, isNull);
    await play(5, shown: 40, level: '360/3');
    expect(player.smoothed.last!.fps, 48);
  });

  group('when new frames are missing', () {
    var second = 0;
    Future<void> play(
      WidgetTester tester,
      int seconds, {
      double ms = 4.2,
      int leftOut = 0,
      String level = '720/4',
    }) async {
      for (var i = 0; i < seconds; i++) {
        final made = _made(level, ms: ms, leftOut: leftOut);
        await report(tester, _playing(second: ++second, smoothing: made, shown: 60));
      }
    }

    testWidgets('a level that is too much is named once, and goes away by itself', (tester) async {
      store.values = {..._known(), 'level': '720/4'};
      await open(tester, video: _film);
      final notice = find.textContaining('more than the GPU has time for');
      await play(tester, 8, ms: 25, leftOut: 30);
      expect(notice, findsOneWidget);
      expect(find.text('Switch to Smooth'), findsOneWidget);
      await tester.pump(const Duration(seconds: 13));
      expect(notice, findsNothing);
      await play(tester, 20, ms: 25, leftOut: 30);
      expect(notice, findsNothing);
      await report(tester, _playing(address: '/v/b.mkv', second: 0));
      await play(tester, 1);
      expect(notice, findsNothing);
    });

    testWidgets('two videos are named only if the GPU has no time for both', (tester) async {
      store.values = {..._known(), 'level': '720/4'};
      player.others = 0.6;
      await open(tester, video: _film);
      await play(tester, 8, ms: 11, leftOut: 30);
      expect(find.textContaining('two videos at once'), findsOneWidget);
      await tap(tester, find.text('Switch to Smooth'));
      expect(player.limits.last, startsWith('max-'));
      expect(find.textContaining('two videos at once'), findsNothing);
    });

    testWidgets('a GPU that has time is not blamed', (tester) async {
      store.values = {..._known(), 'level': '720/4'};
      await open(tester, video: _film);
      await play(tester, 8, leftOut: 30);
      expect(find.text('Some pictures did not arrive in time.'), findsOneWidget);
      expect(find.text('Switch to Smooth'), findsNothing);
    });

    testWidgets('a preset takes a faster level first', (tester) async {
      store.values = {..._known(), 'level': 'quality'};
      await open(tester, video: _film);
      await play(tester, 12, ms: 25, leftOut: 30);
      expect(find.textContaining('has time for'), findsNothing);
      await play(tester, 8, ms: 25, leftOut: 30, level: '360/3');
      expect(find.textContaining('more than the GPU has time for'), findsOneWidget);
      expect(find.text('Switch to Smooth'), findsNothing); // it is as fast as that already
    });
  });

  testWidgets('before the speed test playback begins fast, and rises while every frame comes in time', (tester) async {
    store.values = {'level': 'quality'};
    await open(tester, video: _film);
    var second = 0;
    Future<void> play(int seconds, {double shown = 60}) async {
      for (var i = 0; i < seconds; i++) {
        final level = (player.limits.lastOrNull ?? '').replaceFirst('max-', '');
        await report(tester, _playing(second: ++second, smoothing: _made(level), shown: shown));
      }
    }

    await play(1);
    expect(player.limits.last, 'max-480/3');
    await openSmooth(tester);
    await play(1);
    expect(find.textContaining('to keep up'), findsNothing); // it is on its way up
    await play(12);
    expect(player.limits.last, 'max-720/3');
    await play(12);
    expect(player.limits.last, 'max-720/4');
    await play(5, shown: 40); // that was too much
    expect(player.limits.last, 'max-720/3');
    await play(60);
    expect(player.limits.last, 'max-720/3');
  });

  group('the models', () {
    Future<void> show(WidgetTester tester) => tap(tester, find.text('Settings'));
    Finder button(String model, String text) => find.descendant(
      of: find.ancestor(of: find.text(model), matching: find.byType(Card)),
      matching: find.text(text),
    );

    testWidgets('are listed with what can be done, and only their page asks GitHub', (tester) async {
      await open(tester, size: const Size(1200, 1000));
      expect(rife.asked, 0);
      await show(tester);
      expect(rife.asked, 1);
      expect(find.text('2026-12-22  ·  11 MB  ·  Built in'), findsOneWidget);
      expect(find.text('2027-01-01  ·  12 MB  ·  Not downloaded'), findsOneWidget);
      expect(find.text('2027-02-01  ·  30 MB  ·  Needs RIFE Kit 0.2.0'), findsOneWidget);
      expect(find.text('Sharper.'), findsOneWidget);
      const enhanced = 'RIFE 4.25 lite enhanced', other = 'Other, unfinished';
      expect(button(enhanced, 'In use'), findsOneWidget);
      expect(button(enhanced, 'Remove'), findsNothing);
      expect(button(other, 'Use'), findsOneWidget);
      expect(button(other, 'Remove'), findsOneWidget);
      expect(button('New', 'Download'), findsOneWidget);
      expect(button('Later', 'Download'), findsNothing);
    });

    testWidgets('without a network those on this computer can be used', (tester) async {
      rife
        ..offline = true
        ..offered = [];
      await open(tester, size: const Size(1200, 1000));
      await show(tester);
      expect(find.textContaining('GitHub cannot be reached'), findsOneWidget);
      expect(find.text('Use'), findsOneWidget);
    });

    testWidgets('one is downloaded, stopped, and removed', (tester) async {
      await open(tester, size: const Size(1200, 1000));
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
      expect(button('RIFE 4.25 lite enhanced', 'In use'), findsOneWidget);
    });

    testWidgets('the chosen one goes to the player and is tested', (tester) async {
      store.values = _known();
      await open(tester);
      await wait(tester);
      rife.speedTests.single.finishTest();
      await show(tester);
      await tap(tester, find.text('Use'));
      expect(rife.speedTests.last.arguments, {'model': 'rife-other'});
      rife.speedTests.last.finishTest();
      await tester.pumpAndSettle();
      expect((store.values['speed']! as Json).keys.last, 'a AMD 26.10.1 rife-other 2026-12-22 0.1.0');

      await tap(tester, find.text('Player').first);
      files.next = [_film];
      await tap(tester, find.text('Open file'));
      await report(tester, _playing());
      expect(player.smoothed.single!.model, '/u/other.gguf');
    });

    testWidgets('a test that another choice ends leaves no results', (tester) async {
      await open(tester);
      await wait(tester);
      await show(tester);
      await tap(tester, find.text('Use'));
      expect(rife.speedTests.map((test) => (test.arguments['model'], test.aborted)), [
        ('rife-4.25-lite-enhanced', true),
        ('rife-other', false),
      ]);
      expect(store.values['speed'], isNull);
    });
  });

  testWidgets('while the window is dragged the GPU draws it first', (tester) async {
    store.values = _known();
    await open(tester, video: _film);
    await report(tester, _playing());
    window.dragged.add(Drag.size);
    expect(player.limits, ['max-720/3', null]);
    window.dragged.add(Drag.none);
    expect((player.limits.last, player.gap), ('max-720/3', 0));
    window.dragged.add(Drag.move);
    expect((player.limits.last, player.gap), ('max-720/3', 0.4));
  });

  testWidgets('a screen that shows 120 evenly may have it', (tester) async {
    store.values = _known();
    await open(tester, video: _film);
    await openSmooth(tester);
    await report(tester, _playing(screen: const Screen(rate: 144)));
    expect(find.text('120'), findsNothing);
    await report(tester, _playing(screen: const Screen(rate: 119.98)));
    expect((player.limits.last, player.smoothed.last!.fps), ('max-720/3', null));
    await tap(tester, find.text('120'));
    expect((player.limits.last, player.smoothed.last!.fps), ('max-480/3', 120)); // a new frame has half the time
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

  testWidgets('the performance panel says why pictures are late, where a player tells it', (tester) async {
    await open(tester, video: _film);
    const smoothing = Smoothing(level: '360/3', meanMs: 5, p95Ms: 6);
    await report(
      tester,
      _playing(
        smoothing: smoothing,
        shown: 45,
        lateBecause: (page: 11.6, gpu: 3),
        behind: (ms: 84.2, ownThread: false),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pumpAndSettle();
    expect(find.text('15 per second'), findsOneWidget);
    expect(find.text('12 / 3 per second'), findsOneWidget);
    expect(find.text('84 ms · page'), findsOneWidget);
    await report(tester, _playing(second: 2, smoothing: smoothing, shown: 45));
    expect(find.text('Page / GPU busy'), findsNothing);
  });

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
            smoothing: const Smoothing(level: '720/3', meanMs: 14.2, p95Ms: 15),
            media: everything,
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pumpAndSettle();
        final seen = <String>{};
        void named() {
          // An icon alone says nothing to somebody who does not know it
          for (final icon in find.byType(Icon).evaluate()) {
            final button = icon.findAncestorWidgetOfExactType<PictureButton>();
            if (button == null && icon.findAncestorWidgetOfExactType<PanelButton>() != null) continue;
            if (icon.findAncestorWidgetOfExactType<PictureMenu>() != null) continue;
            if (icon.findAncestorWidgetOfExactType<PanelLink>() != null) continue;
            expect(icon.findAncestorWidgetOfExactType<Named>()?.name, isNotEmpty, reason: '${icon.widget}');
          }
        }

        named();
        for (final icon in const [
          Icons.video_library_outlined,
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
          named();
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
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pumpAndSettle();
        expect(find.byType(PanelCard), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await rightClick(tester, tester.getRect(find.byType(VideoView)).bottomRight - const Offset(5, 5));
        expect(tester.takeException(), isNull);
        final menu = tester.getRect(find.byKey(const ValueKey('menu')));
        expect(
          (Offset.zero & size).expandToInclude(menu),
          Offset.zero & size,
          reason: 'all of the menu is in the window',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(PictureMenu), findsNothing);
        // Two clicks away in every size: the button, or the one of what has no room, and the control
        final l10n = lookupL10n(Locale(language));
        expect(
          seen,
          containsAll([
            l10n.quality,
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

  testWidgets('subtitles stand at the bottom, and the slider lifts them from there', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing(media: everything));
    await tap(tester, find.byIcon(Icons.subtitles_outlined).last);
    final amount = find.byType(Amount).last;
    Finder says(String text) => find.descendant(of: amount, matching: find.text(text));
    expect(says('Bottom'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider).last).value, 0);
    await tap(tester, find.descendant(of: amount, matching: find.byIcon(Icons.add)));
    expect(says('1%'), findsOneWidget);
    await tester.drag(find.byType(Slider).last, const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(says('Top'), findsOneWidget);
    await tap(tester, find.descendant(of: amount, matching: find.byIcon(Icons.restart_alt)));
    expect(says('Bottom'), findsOneWidget);
  });

  testWidgets('a button says its name and key when the mouse rests on it', (tester) async {
    await open(tester, video: _film);
    await report(tester, _playing(media: everything));
    await tap(tester, find.byIcon(Icons.subtitles_outlined).last);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    for (final (icon, name, key) in [
      (find.byIcon(Icons.fullscreen), 'Full screen', 'f'),
      (find.byIcon(Icons.add).at(1), 'More: Subtitle delay', 'Z'),
      (find.byIcon(Icons.close), 'Close', 'Esc'),
    ]) {
      await mouse.moveTo(tester.getCenter(icon));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('$name   $key', findRichText: true), findsOneWidget, reason: name);
      if (icon.evaluate().single.widget case Icon(icon: Icons.add)) {
        final says = tester.getTopLeft(find.text('$name   $key', findRichText: true));
        expect(says.dy, greaterThan(tester.getBottomLeft(icon).dy), reason: 'the number stands above the button');
      }
    }
  });

  group('the menu of the right mouse button', () {
    const at = Offset(300, 200);
    Future<void> openMenu(WidgetTester tester, {Media media = const Media(), bool paused = false}) async {
      await open(tester, video: _film);
      await report(tester, _playing(media: media, paused: paused));
      player.commands.clear();
      await rightClick(tester, at);
    }

    testWidgets('opens at the pointer with the key of every line, and closes without doing anything', (tester) async {
      await openMenu(tester);
      expect(tester.getTopLeft(find.byKey(const ValueKey('menu'))), at);
      for (final (name, key) in [
        ('Pause', 'Space'),
        ('Screenshot', 's'),
        ('Copy the picture', 'Ctrl + c'),
        ('Full screen', 'f'),
        ('Open file', 'Ctrl + o'),
      ]) {
        final line = find.ancestor(of: find.text(name), matching: find.byType(MenuLine));
        expect(
          find.descendant(of: line, matching: find.text(key)),
          findsOneWidget,
          reason: name,
        );
      }
      await rightClick(tester, const Offset(500, 100));
      expect(tester.getTopLeft(find.byKey(const ValueKey('menu'))), const Offset(500, 100));
      await tester.tapAt(const Offset(100, 600));
      await tester.pumpAndSettle();
      expect(find.byType(PictureMenu), findsNothing);
      await rightClick(tester, at);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PictureMenu), findsNothing);
      expect(player.commands, isEmpty);
    });

    testWidgets('does what a line says and is gone', (tester) async {
      await openMenu(tester, paused: true);
      await tap(tester, find.text('Play'));
      expect(player.commands, [
        ['cycle', 'pause'],
      ]);
      expect(find.byType(PictureMenu), findsNothing);
      await rightClick(tester, at);
      await tap(tester, find.text('Show in folder'));
      expect(files.shown, [_film]);
      await rightClick(tester, at);
      await tap(tester, find.text('Keys'));
      expect(find.byType(PanelCard), findsOneWidget);
    });

    testWidgets('marks what is on', (tester) async {
      await openMenu(tester);
      Finder mark(String name) => find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(MenuLine)),
        matching: find.byIcon(Icons.check),
      );
      expect(mark('Smooth motion'), findsOneWidget);
      expect(mark('Window on top'), findsNothing);
      await tap(tester, find.text('Window on top'));
      expect(window.onTop, isTrue);
      await rightClick(tester, at);
      expect(mark('Window on top'), findsOneWidget);
      await tap(tester, find.text('Smooth motion'));
      await rightClick(tester, at);
      expect(mark('Smooth motion'), findsNothing);
    });

    testWidgets('loops a part of the film, whose end can be taken away again', (tester) async {
      await openMenu(tester);
      await tap(tester, find.text('Repeat'));
      expect(find.text('End the section'), findsNothing);
      player.position.value = const Duration(seconds: 7);
      await tap(tester, find.text('Repeat from here'));
      expect(player.commands, [
        ['set_property', 'ab-loop-a', 7.0],
      ]);
      await report(tester, _playing(media: const Media(sectionStart: Duration(seconds: 7))));
      await rightClick(tester, at);
      await tap(tester, find.text('Repeat'));
      await tap(tester, find.text('End the section'));
      expect(player.commands.skip(1), [
        ['set_property', 'ab-loop-a', 'no'],
        ['set_property', 'ab-loop-b', 'no'],
      ]);
    });

    testWidgets('copies the picture', (tester) async {
      player.still = Uint8List.fromList([1, 2, 3]);
      await openMenu(tester);
      await tap(tester, find.text('Copy the picture'));
      expect(window.copied, [1, 2, 3]);
      expect(find.text('Picture copied'), findsOneWidget);
    });

    testWidgets('has the tracks one level deep, and the panel for what has a slider', (tester) async {
      await openMenu(tester, media: everything);
      await tap(tester, find.text('Sound'));
      await tap(tester, find.text('Deutsch'));
      expect(player.commands, [
        ['set_property', 'aid', 2],
      ]);
      await rightClick(tester, at);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      Future<void> rest(String line) async {
        await mouse.moveTo(tester.getCenter(find.text(line)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }

      await rest('Speed');
      expect(find.text('1.5×'), findsOneWidget, reason: 'the list opens under the mouse');
      await rest('Subtitles');
      expect(find.text('1.5×'), findsNothing);
      await tap(tester, find.text('Adjust…'));
      expect(tester.widget<PanelCard>(find.byType(PanelCard)).controls.panel, Panel.subtitles);
      expect(find.byType(PictureMenu), findsNothing);
    });

    testWidgets('keeps its lists in the window', (tester) async {
      for (final (size, at) in const [
        (Size(1200, 720), Offset(1190, 710)),
        (Size(400, 225), Offset(200, 100)),
        (Size(1200, 720), Offset(2, 2)),
      ]) {
        await open(tester, video: _film, size: size);
        await report(tester, _playing(media: everything));
        await rightClick(tester, at);
        await tap(tester, find.text('Speed'));
        final list = find.ancestor(of: find.text('1.5×'), matching: find.byType(OnPicture));
        final place = tester.getRect(list);
        expect((Offset.zero & size).expandToInclude(place), Offset.zero & size, reason: '$size $at');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('has nothing to show of a link', (tester) async {
      await open(tester, video: 'https://a.example/v');
      await report(tester, _playing(address: 'https://a.example/v'));
      await rightClick(tester, at);
      expect(find.text('Show in folder'), findsNothing);
    });

    testWidgets('tells about the file', (tester) async {
      player.properties = {
        'file-size': 734003200,
        'file-format': 'mkv,webm',
        'duration': 600.0,
        'video-params': {'gamma': 'pq'},
        'track-list': [
          {'type': 'video', 'selected': true, 'codec': 'hevc', 'demux-w': 3840, 'demux-h': 2160, 'demux-fps': 23.976},
          {'type': 'audio', 'selected': true, 'codec': 'eac3', 'demux-channel-count': 6, 'demux-samplerate': 48000},
        ],
      };
      await openMenu(tester);
      await tap(tester, find.text('File details'));
      for (final text in [
        'a.mkv',
        '/v',
        '700 MB',
        '10:00',
        'HEVC  ·  3840 × 2160  ·  23.98 fps  ·  HDR10',
        '9.8 Mbit/s',
        'EAC3  ·  6 channels  ·  48 kHz',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });
  });

  testWidgets('of a long path the end is shown', (tester) async {
    final long = '/v/${'folder/' * 20}season 2/e.mkv';
    store.values = {
      'recent': [
        {'address': long, 'title': 'A series', 'position': 90, 'duration': 600},
      ],
    };
    await open(tester);
    final shown = tester.widget<Text>(find.textContaining('season 2')).data!;
    expect(shown, allOf(startsWith('…/folder'), endsWith('season 2/e.mkv')));
    final line = tester.renderObject<RenderParagraph>(find.text(shown, findRichText: true).last);
    expect(line.didExceedMaxLines, isFalse);
  });

  testWidgets('two films with one name are told apart by their folders', (tester) async {
    Json seen(String address) => {'address': address, 'title': 'e.mkv', 'position': 90, 'duration': 600};
    store.values = {
      'recent': [seen('/v/one/e.mkv'), seen('/v/two/e.mkv'), seen('/v/x/../one/e.mkv')],
    };
    await open(tester);
    expect(find.text('e.mkv'), findsNWidgets(2));
    expect(find.text('/v/one'), findsOneWidget);
    expect(find.text('/v/two'), findsOneWidget);
    await tap(tester, find.text('/v/two'));
    expect(player.opened.single.address, '/v/two/e.mkv');
    await report(tester, _playing(address: '/v/two/e.mkv'));
    await tap(tester, find.byIcon(Icons.video_library_outlined));
    expect(find.text('/v/one'), findsOneWidget);
    expect(find.text('/v/two'), findsNothing);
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
