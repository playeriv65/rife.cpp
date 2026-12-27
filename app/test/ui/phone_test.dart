// The panel on a phone and on a tablet: fingers instead of a mouse, bars below, panels as sheets.
//   PHONE_SHOTS=<folder> flutter test test/ui/phone_test.dart      also a picture of every page

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/controls.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/player/controls_view.dart';
import 'package:rife_panel/src/ui/player/panels.dart';
import 'package:rife_panel/src/ui/player/video_view.dart';

import '../support/memory_handheld.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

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
  setUpAll(() async {
    await loadRoboto();
    if (Platform.environment['PHONE_SHOTS'] == null) return;
    for (final (name, file) in [
      (
        'MaterialIcons',
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ),
      if (Platform.environment['CJK_FONT'] case final font?) ('Roboto', font),
    ]) {
      final bytes = ByteData.sublistView(File(file).readAsBytesSync());
      await (FontLoader(name)..addFont(Future.value(bytes))).load();
    }
  });
  setUp(() {
    player = MemoryPlayer();
    phone = MemoryHandheld();
    window = MemoryWindow()..pictureBelow = true;
    files = PinnedFiles();
  });
  tearDown(() => phone.close());

  Future<void> open(WidgetTester tester, Size size, {String? video, String language = 'en'}) async {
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
          rife: MemoryRife(),
          files: files,
          player: player,
          window: window,
          preferences: await Preferences.load(
            MemoryStore({
              'language': language,
              'recent': [
                {'address': filmAddress, 'title': 'A film.mkv', 'position': 420, 'duration': 6720},
              ],
            }),
          ),
          handheld: phone,
          video: video,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) async {
    final folder = Platform.environment['PHONE_SHOTS'];
    if (folder == null) return;
    await tester.runAsync(() async {
      final image = await (app.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(p.join(folder, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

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
