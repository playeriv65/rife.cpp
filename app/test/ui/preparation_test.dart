// How the program prepares itself: a panel on its first page, a line on that of the player.
//   HOME_SHOTS=<folder> CJK_FONT=<font> flutter test test/ui/preparation_test.dart      also pictures of it

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/preparation.dart';
import 'package:rife_panel/src/ui/tools_page.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

final _shots = Platform.environment['HOME_SHOTS'];
const _films = [
  {'address': '/v/a.mkv', 'title': 'Tears of Steel.mkv', 'position': 420, 'duration': 734},
  {'address': '/v/b.mkv', 'title': 'Big Buck Bunny.mp4', 'position': 60, 'duration': 596},
];

void main() {
  late MemoryRife rife;
  late MemoryStore store;
  final app = GlobalKey();
  setUpAll(() async {
    await loadRoboto();
    if (_shots == null) return;
    for (final (name, file) in [
      (
        'MaterialIcons',
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ),
      if (Platform.environment['CJK_FONT'] case final font?) ('Microsoft YaHei UI', font),
    ]) {
      final bytes = ByteData.sublistView(File(file).readAsBytesSync());
      await (FontLoader(name)..addFont(Future.value(bytes))).load();
    }
  });
  setUp(() {
    rife = MemoryRife();
    store = MemoryStore({'recent': _films});
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1280, 720),
    String language = 'en',
    Brightness brightness = Brightness.light,
    bool browser = false,
    bool player = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher
      ..localesTestValue = [Locale(language)]
      ..platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      RepaintBoundary(
        key: app,
        child: PanelApp(
          key: UniqueKey(), // a new start
          rife: rife,
          files: PinnedFiles(),
          player: MemoryPlayer(),
          window: MemoryWindow(),
          preferences: await Preferences.load(store),
          browser: browser,
          onDownloads: browser ? () {} : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (player != browser) {
      await tester.tap(
        find.byIcon(player ? Icons.play_circle_outline : Icons.grid_view),
      ); // a browser begins with the player
      await tester.pumpAndSettle();
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (_shots == null) return;
    await tester.runAsync(() async {
      final image = await (app.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(p.join(_shots!, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  final panel = find.byType(Preparation);
  Finder inPanel(Finder finder) => find.descendant(of: panel, matching: finder);
  Color? colorOf(WidgetTester tester, IconData icon) => tester.widget<Icon>(inPanel(find.byIcon(icon)).first).color;

  bool inPanelText(String text) => inPanel(find.text(text)).evaluate().isNotEmpty;

  /// From red to green, with a look at each step.
  Future<void> prepare(WidgetTester tester, Future<void> Function(String step) look, {double slowdown = 1}) async {
    await look('1-first-start');
    final run = rife.speedTests.last;
    run.compiles({
      'test_picture': [23, 38],
    });
    await tester.pumpAndSettle();
    await look('2-compiling');
    run.compiles({
      '360/3': [34, 34],
      '720/3': [28, 35],
      '720/4': [21, 39],
    });
    await tester.pumpAndSettle();
    await look('3-compiling-levels');
    run.finds(1);
    await tester.pumpAndSettle();
    await look('4-one-ready');
    run.finds(2);
    await tester.pumpAndSettle();
    await look('5-half-green');
    run.finds(3);
    await tester.pumpAndSettle();
    if (panel.evaluate().isNotEmpty) {
      expect(inPanelText('Measuring 1440p and 4K') || inPanelText('正在测 1440p 和 4K'), isTrue);
    }
    run.finishTest(slowdown: slowdown);
    await tester.pumpAndSettle();
    await look('6-ready');
  }

  testWidgets('presets turn from red to green while the program prepares itself', (tester) async {
    await open(tester);
    expect(rife.speedTests, hasLength(1)); // at once
    final signs = <String, (int, int, int)>{};
    final colors = <Color?>{};
    await prepare(tester, (step) async {
      int count(IconData icon) => inPanel(find.byIcon(icon)).evaluate().length;
      signs[step] = (count(Icons.radio_button_unchecked), count(Icons.timelapse), count(Icons.check_circle));
      if (step == '1-first-start') {
        expect(inPanel(find.text('Not ready')), findsNWidgets(3));
        colors.add(colorOf(tester, Icons.radio_button_unchecked));
      }
      if (step == '2-compiling') {
        expect(inPanel(find.text('Compiling 23 / 38')), findsNWidgets(3));
        colors.add(colorOf(tester, Icons.timelapse));
      }
    });
    colors.add(colorOf(tester, Icons.check_circle));
    expect(signs.values, [(3, 0, 0), (0, 3, 0), (0, 3, 0), (0, 2, 1), (0, 1, 2), (0, 0, 3)]);
    expect(colors, hasLength(3));
    for (final text in ['720 lines, block 4', '7.9 / 20.8 ms', 'AMD Radeon 780M', 'Measure again']) {
      expect(inPanel(find.text(text)), findsOneWidget);
    }
    expect(inPanel(find.textContaining('Memory 86 GB/s · 4.79 TFLOPS · measured ')), findsOneWidget);
  });

  testWidgets('the page of the player has one line, while something is not ready', (tester) async {
    await open(tester, player: true);
    expect(panel, findsNothing);
    final line = find.byType(PreparationLine);
    String said() =>
        [for (final text in tester.widgetList<Text>(find.descendant(of: line, matching: find.byType(Text)))) text.data]
            .join(' ');
    final all = <String>{};
    await prepare(tester, (_) async => all.add(said()));
    expect(all, [
      'Smooth Not ready',
      'Smooth Compiling 23 / 38',
      'Smooth Measuring',
      'Balanced Measuring',
      'Quality Measuring',
      '',
    ]);

    store.values = const {};
    await open(tester, player: true);
    rife.speedTests.last.fail('wrong_picture');
    await tester.pumpAndSettle();
    expect(said(), contains('This GPU computes wrong pictures'));
  });

  testWidgets('new presets are said in a line', (tester) async {
    await open(tester);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    await open(tester);
    for (var i = 0; i < 2; i++) {
      rife.speedTests.last.finishTest(slowdown: 2);
      await tester.pumpAndSettle();
    }
    expect(find.text('New frames take 100% longer now, presets adapted'), findsOneWidget);
    await tester.tap(find.text('Measure again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('presets adapted'), findsNothing);
    expect(rife.speedTests.last.arguments, isNot(contains('extent')));
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(rife.speedTests.last.aborted, isTrue);
    expect(inPanel(find.byIcon(Icons.check_circle)), findsNWidgets(3));
  });

  testWidgets('a GPU that is too slow, a wrong picture and a missing network are said there', (tester) async {
    await open(tester);
    rife.speedTests.last.finishTest(slowdown: 9);
    await tester.pumpAndSettle();
    expect(inPanel(find.textContaining('Too slow')), findsNWidgets(3));

    store.values = const {};
    await open(tester);
    rife.speedTests.last.fail('wrong_picture');
    await tester.pumpAndSettle();
    expect(inPanel(find.textContaining('This GPU computes wrong pictures')), findsOneWidget);
    expect(inPanel(find.text('Not ready')), findsNothing);

    rife.models = [];
    await open(tester);
    expect(inPanel(find.textContaining('The model file is missing')), findsOneWidget);
  });

  testWidgets('a browser says what it knows and starts nothing', (tester) async {
    await open(tester, browser: true);
    await tester.pump(const Duration(seconds: 10));
    expect(rife.speedTests, isEmpty);
    expect(inPanel(find.text('AMD Radeon 780M')), findsOneWidget);
    expect(inPanel(find.text('Not ready')), findsNothing);
    await tester.tap(inPanel(find.text('Measure')));
    await tester.pumpAndSettle();
    rife.speedTests.last.compiles(const {}); // it cannot count them
    await tester.pumpAndSettle();
    expect(inPanel(find.text('Measuring')), findsNWidgets(3));
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(inPanel(find.byIcon(Icons.check_circle)), findsNWidgets(3));
    await open(tester, browser: true); // the next visit
    expect(inPanel(find.byIcon(Icons.check_circle)), findsNWidgets(3));
  });

  for (final size in const [Size(1600, 900), Size(1280, 720), Size(960, 640), Size(420, 860), Size(860, 420)]) {
    for (final language in ['en', 'zh']) {
      testWidgets('it covers nothing at $size in $language', (tester) async {
        await open(tester, size: size, language: language);
        rife.speedTests.last.finishTest(slowdown: 9);
        await tester.pumpAndSettle();
        final place = tester.getRect(panel);
        for (final other in [for (final tool in Tool.values) find.byKey(GlobalObjectKey(tool))]) {
          expect(place.overlaps(tester.getRect(other)), isFalse);
        }
      });
    }
  }

  if (_shots == null) return;
  for (final brightness in Brightness.values) {
    testWidgets('pictures: ${brightness.name}', (tester) async {
      await open(tester, language: 'zh', brightness: brightness);
      await prepare(tester, (step) => shot(tester, '${brightness.name}-$step'));
    });
  }
  testWidgets('pictures: the page of the player', (tester) async {
    await open(tester, language: 'zh', brightness: Brightness.dark, player: true);
    await prepare(tester, (step) => shot(tester, 'player-$step'));
  });
  for (final (name, size, language, brightness, slowdown) in [
    ('english', const Size(1280, 720), 'en', Brightness.light, 1.0),
    ('large', const Size(1920, 1080), 'zh', Brightness.dark, 1.0),
    ('weak', const Size(1280, 720), 'zh', Brightness.dark, 3.5),
    ('too-weak', const Size(1280, 720), 'zh', Brightness.dark, 9.0),
    ('too-weak-english', const Size(1280, 720), 'en', Brightness.light, 9.0),
    ('narrow', const Size(480, 860), 'zh', Brightness.dark, 1.0),
    ('narrow-too-weak-english', const Size(480, 860), 'en', Brightness.light, 9.0),
  ]) {
    testWidgets('pictures: $name', (tester) async {
      await open(tester, size: size, language: language, brightness: brightness);
      rife.speedTests.last.finishTest(slowdown: slowdown);
      await tester.pumpAndSettle();
      await shot(tester, name);
    });
  }
  testWidgets('pictures: new presets, wrong picture, browser', (tester) async {
    await open(tester, language: 'zh');
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    await open(tester, language: 'zh');
    await shot(tester, 'later-start-1');
    for (var i = 0; i < 2; i++) {
      rife.speedTests.last.finishTest(slowdown: 2);
      await tester.pumpAndSettle();
    }
    await shot(tester, 'later-start-2-slower');
    store.values = const {};
    await open(tester, language: 'zh');
    rife.speedTests.last.fail('wrong_picture');
    await tester.pumpAndSettle();
    await shot(tester, 'wrong-picture');
    store.values = const {};
    await open(tester, language: 'zh', browser: true);
    await shot(tester, 'browser');
  });
}
