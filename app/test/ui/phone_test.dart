// The panel on a phone and on a tablet: fingers instead of a mouse, bars below, panels as sheets.
//   PICTURES=<folder> flutter test test/ui/phone_test.dart      also a picture of every page

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/browsing.dart';
import 'package:rife_panel/src/state/controls.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/browser/browser_page.dart';
import 'package:rife_panel/src/ui/browser/tabs_page.dart';
import 'package:rife_panel/src/ui/device_page.dart';
import 'package:rife_panel/src/ui/player/controls_view.dart';
import 'package:rife_panel/src/ui/player/panels.dart';
import 'package:rife_panel/src/ui/player/video_view.dart';

import '../support/memory_handheld.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/memory_web_pages.dart';
import '../support/pictures.dart';
import '../support/pinned_files.dart';

const _sizes = {
  'phone': Size(412, 915),
  'phone-wide': Size(915, 412),
  'tablet': Size(712, 1138),
  'tablet-wide': Size(1138, 712),
};

const filmAddress = 'content://films/1';

/// A film with new frames in it and everything that a film can have.
PlayerStatus film() => const PlayerStatus(
  address: filmAddress,
  title: 'A film with a long name (2024) 1080p.mkv',
  screen: Screen(width: 2772, height: 1272, rate: 60),
  width: 1920,
  height: 1080,
  position: Duration(minutes: 7),
  sourceFps: 24,
  fps: 60,
  fullScreen: true,
  smoothing: Smoothing(level: '720/4', meanMs: 17.9, p95Ms: 18.5),
  shown: 60,
  duration: Duration(hours: 1, minutes: 52),
  media: Media(
    sound: [
      Track(id: 1, title: 'Stereo', language: 'eng', codec: 'aac', selected: true),
      Track(id: 2, language: 'ger'),
    ],
    subtitles: [
      Track(id: 1, title: 'A long title of subtitles for people who hear nothing', language: 'eng', selected: true),
    ],
    chapters: [Chapter('Prologue', Duration.zero), Chapter('', Duration(minutes: 5))],
    codec: 'hevc',
  ),
);

Controls controlsOf(WidgetTester tester) => tester.widget<ControlsView>(find.byType(ControlsView)).playback.controls;

/// The rounded corners and the camera of a phone, by the way it is held.
EdgeInsets _edges(Size size) =>
    size.width > size.height ? const EdgeInsets.only(left: 36, bottom: 20) : const EdgeInsets.only(top: 36, bottom: 20);

void main() {
  late MemoryPlayer player;
  late MemoryHandheld phone;
  late MemoryWindow window;
  late PinnedFiles files;
  final app = GlobalKey();
  setUpAll(loadFonts);
  setUp(() {
    player = MemoryPlayer();
    phone = MemoryHandheld();
    window = MemoryWindow()..pictureBelow = true;
    files = PinnedFiles();
  });
  tearDown(() => phone.close());

  Future<void> open(
    WidgetTester tester,
    Size size, {
    String? video,
    String language = 'en',
    MemoryRife? rife,
    BrowserParts? browser,
    String? opensWith,
  }) async {
    const ratio = 2.0;
    final edges = _edges(size) * ratio;
    final padding = FakeViewPadding(left: edges.left, top: edges.top, right: edges.right, bottom: edges.bottom);
    tester.view
      ..physicalSize = size * ratio
      ..devicePixelRatio = ratio
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: app,
        child: PanelApp(
          rife: rife ?? MemoryRife(),
          files: files,
          player: player,
          window: window,
          preferences: await Preferences.load(
            MemoryStore({
              'language': language,
              'open_with': ?opensWith,
              'recent': [
                {'address': filmAddress, 'title': 'A film.mkv', 'position': 420, 'duration': 6720},
              ],
            }),
          ),
          handheld: phone,
          browserParts: browser,
          video: video,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) => takePicture(tester, app, name);

  Future<void> plays(WidgetTester tester, PlayerStatus status) async {
    player.status!.add(status);
    await tester.pumpAndSettle();
  }

  for (final MapEntry(key: device, value: size) in _sizes.entries) {
    for (final language in ['en', 'zh']) {
      testWidgets('every page and panel fits a $device in $language', (tester) async {
        await open(tester, size, language: language);
        final icons = {
          'tools': Icons.grid_view,
          'player': Icons.play_circle_outline,
          'device': Icons.memory,
          'settings': Icons.settings_outlined,
        };
        for (final MapEntry(key: page, value: icon) in icons.entries) {
          await tester.tap(find.byIcon(icon).first);
          await tester.pumpAndSettle();
          await shot(tester, '$device-$language-$page');
        }
        expect(find.byType(NavigationBar), size.width < 600 ? findsOneWidget : findsNothing);

        phone.films.add(filmAddress);
        await tester.pumpAndSettle();
        await plays(tester, film());
        await shot(tester, '$device-$language-film');
        expect(tester.getRect(find.byType(VideoView)), Offset.zero & size);
        final controls = controlsOf(tester);
        for (final panel in Panel.values.where((panel) => panel != Panel.keys && panel != Panel.comparison)) {
          controls.toggle(panel);
          await tester.pumpAndSettle();
          if (find.byType(PanelCard).evaluate().isEmpty) continue;
          await shot(tester, '$device-$language-film-${panel.name}');
          final card = tester.getRect(find.byType(PanelCard)), whole = Offset.zero & size;
          expect(whole.expandToInclude(card), whole, reason: panel.name);
          controls.toggle(null);
          await tester.pumpAndSettle();
        }
      });
    }
  }

  testWidgets('the browser has a place of its own below, and "back" leads to where one was', (tester) async {
    final pages = MemoryWebPages(), size = _sizes['phone']!;
    addTearDown(pages.end);
    final parts = await memoryBrowser(pages);
    await open(tester, size, browser: parts);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      [for (final one in bar.destinations) (one as NavigationDestination).label],
      ['This device', 'Player', 'Browser', 'Tools', 'Settings'],
    );
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    Future<void> toBrowser() async {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Browser')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1)); // a page that loads never settles
      expect(find.byType(BrowserPage), findsOneWidget);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    int chosen() => tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    await toBrowser();
    await tester.tap(find.text('Weibo'));
    await tester.pump();
    pages.say('https://m.weibo.cn/', title: 'Weibo');
    await tester.pumpAndSettle();
    phone.films.add(filmAddress); // the browser closes, its tab stays
    await tester.pumpAndSettle();
    expect(find.byType(BrowserPage), findsNothing);
    await tester.binding.handlePopRoute();
    player.status!.add(const PlayerStatus());
    await tester.pumpAndSettle();
    expect(chosen(), 1);

    await toBrowser();
    expect(pages.calls.last, contains('https://m.weibo.cn/'));
    pages.say('https://m.weibo.cn/', title: 'Weibo');
    await back();
    expect(find.byType(BrowserPage), findsNothing);
    expect(chosen(), 1);
    expect(parts.library.tabs.single.address, 'https://m.weibo.cn/');

    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    expect(find.text('Browser'), findsOneWidget); // only in the bar
  });

  testWidgets('the app can open with the browser, over the page of this device', (tester) async {
    final pages = MemoryWebPages(), size = _sizes['phone']!;
    addTearDown(pages.end);
    await open(tester, size, browser: await memoryBrowser(pages));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Browser'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Browser')).selected, isTrue);

    await tester.pumpWidget(const SizedBox());
    await open(tester, size, browser: await memoryBrowser(pages), opensWith: 'browser');
    expect(find.byType(BrowserPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(BrowserPage), findsNothing);
    expect(find.byType(DevicePage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await open(tester, size, browser: await memoryBrowser(pages), opensWith: 'browser', video: filmAddress);
    expect(find.byType(BrowserPage), findsNothing);
  });

  testWidgets('a film goes on in a small window when the user goes to the home screen', (tester) async {
    await open(tester, _sizes['phone-wide']!, video: filmAddress);
    await plays(tester, film());
    expect(phone.shrinks, isTrue);
    void go(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    player.commands.clear();
    phone.smaller.add(null);
    await tester.pump();
    go([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    await tester.pumpAndSettle();
    final playback = tester.widget<ControlsView>(find.byType(ControlsView)).playback;
    expect(playback.small, isTrue);
    expect(window.small, isNull); // Android has done it already
    expect(playback.controls.shown, isFalse);
    expect(player.commands, isNot(contains(equals(['set_property', 'pause', true]))));

    phone.larger.add(null);
    await tester.pumpAndSettle();
    expect(playback.small, isFalse);
  });

  testWidgets('the small window by itself can be switched off', (tester) async {
    await open(tester, _sizes['phone']!);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Go on in a small window on the home screen'));
    await tester.pumpAndSettle();
    expect(phone.shrinks, isFalse);
  });

  testWidgets('the browser has the GPU for itself', (tester) async {
    final rife = MemoryRife(), pages = MemoryWebPages();
    addTearDown(pages.end);
    await open(tester, _sizes['phone']!, rife: rife, browser: await memoryBrowser(pages));
    expect(rife.speedTests.single.aborted, isFalse);
    pages.icon.add('https://a.com/');
    // Not until all is still: the page loads for ever
    for (var i = 0; i < 3; ++i) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(BrowserPage), findsOneWidget);
    expect(rife.speedTests.single.aborted, isTrue);
  });

  testWidgets('what is opened from outside comes in front of the pages of the browser', (tester) async {
    final pages = MemoryWebPages();
    addTearDown(pages.end);
    await open(tester, _sizes['phone']!, browser: await memoryBrowser(pages));
    // Not until all is still: the page loads for ever
    Future<void> settle() async {
      for (var i = 0; i < 3; ++i) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    pages.icon.add('https://a.com/');
    await settle();
    await tester.tap(find.byTooltip('Tabs'));
    await settle();
    expect(find.byType(TabsPage), findsOneWidget);
    pages.icon.add('https://b.com/');
    await settle();
    expect(find.byType(TabsPage), findsNothing);
    expect(find.byType(BrowserPage), findsOneWidget);

    await tester.tap(find.byTooltip('Tabs'));
    await settle();
    phone.films.add(filmAddress);
    await settle();
    expect(find.byType(TabsPage), findsNothing);
    expect(find.byType(BrowserPage), findsNothing);
  });

  testWidgets('fingers on the film', (tester) async {
    const size = Size(915, 412);
    await open(tester, size, video: filmAddress);
    await plays(tester, film());
    final controls = controlsOf(tester)..sleep();
    await tester.pumpAndSettle();
    player.commands.clear();

    await tester.tapAt(const Offset(450, 200));
    await tester.pump(kDoubleTapTimeout);
    expect(controls.shown, isTrue);
    controls.sleep();
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(850, 200));
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(const Offset(850, 200));
    await tester.pump();
    expect(player.commands.last, ['seek', 10, 'relative+exact']);
    expect(find.textContaining('10'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));

    await tester.dragFrom(const Offset(700, 300), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(phone.loud, greaterThan(0.7));
    await tester.dragFrom(const Offset(200, 100), const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(phone.bright, lessThan(0.3));

    player.commands.clear();
    final finger = await tester.startGesture(const Offset(450, 200));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    expect(player.commands.last, ['set_property', 'speed', 2.0]);
    await finger.up();
    await tester.pumpAndSettle();
    expect(player.commands.last, ['set_property', 'speed', 1.0]);
  });

  testWidgets('a link is typed or comes from another app, and what is wrong with it is said', (tester) async {
    await open(tester, const Size(412, 915));
    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.link));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://a.example/v.mp4');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(player.opened.last.address, 'https://a.example/v.mp4');
    player.status!.addError(const PlayerException('unplayable', ''));
    await tester.pumpAndSettle();
    expect(find.textContaining('This link cannot be played'), findsOneWidget);
    expect(find.textContaining('yt-dlp'), findsNothing); // which no phone has

    phone.films.add('https://b.example/v.mp4');
    await tester.pumpAndSettle();
    expect(player.opened.last.address, 'https://b.example/v.mp4');
    player.status!.addError(const PlayerException('untrusted', ''));
    await tester.pumpAndSettle();
    expect(find.textContaining('certificate of b.example'), findsOneWidget);
  });

  testWidgets('nothing shines through a sheet, which lies over the bar', (tester) async {
    await open(tester, const Size(412, 915), video: filmAddress);
    await plays(tester, film());
    controlsOf(tester).toggle(Panel.sound);
    await tester.pumpAndSettle();
    final boxes = find.descendant(of: find.byType(PanelCard), matching: find.byType(DecoratedBox));
    final color = (tester.widgetList<DecoratedBox>(boxes).first.decoration as BoxDecoration).color!;
    expect(color.a, 1);
  });

  testWidgets('the list of the last films does not name the part of Android that a film came from', (tester) async {
    await open(tester, const Size(412, 915));
    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pumpAndSettle();
    expect(find.text('A film.mkv'), findsOneWidget);
    expect(find.text(Uri.parse(filmAddress).host), findsNothing);
  });

  testWidgets('a film that waited in the background shows how it goes on', (tester) async {
    await open(tester, const Size(915, 412), video: filmAddress);
    await plays(tester, film());
    final controls = controlsOf(tester)..sleep();
    void go(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    go([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    await tester.pump(const Duration(seconds: 10));
    expect(controls.shown, isFalse);
    go([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pump();
    expect(controls.shown, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('nothing is measured while nobody sees it: a phone lowers the clock then', (tester) async {
    final rife = MemoryRife();
    await open(tester, _sizes['phone']!, rife: rife);
    expect(rife.speedTests, hasLength(1));
    void go(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    go([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    await tester.pumpAndSettle();
    expect(rife.speedTests.single.aborted, isTrue);
    expect(rife.rated, 0); // what waited for it does not begin either
    go([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pumpAndSettle();
    expect(rife.speedTests, hasLength(2));
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(rife.rated, 1);
    go([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pumpAndSettle();
    expect(rife.speedTests, hasLength(2)); // it is known now
  });

  testWidgets('"back" closes a panel, then the film', (tester) async {
    await open(tester, const Size(915, 412), video: filmAddress);
    await plays(tester, film());
    final controls = controlsOf(tester)..toggle(Panel.sound);
    await tester.pumpAndSettle();
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await back();
    expect(controls.panel, isNull);
    player.commands.clear();
    await back();
    expect(player.commands, contains(equals(['stop'])));
  });

  testWidgets('nothing of the film goes the way of a computer', (tester) async {
    await open(tester, const Size(915, 412), video: filmAddress);
    await plays(tester, film());
    expect(player.laid, isEmpty);
  });
}
