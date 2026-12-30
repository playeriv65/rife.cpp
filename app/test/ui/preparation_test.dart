// How the program prepares itself: the table of all levels on its first page with a line above it, a line on that of the player.
//   DEVICE_SHOTS=<folder> CJK_FONT=<font> flutter test test/ui/preparation_test.dart      also pictures of it

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/device_page.dart';
import 'package:rife_panel/src/ui/level_table.dart';
import 'package:rife_panel/src/ui/preparation.dart';
import 'package:rife_panel/src/ui/timing_sign.dart';

import '../support/memory_handheld.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

final _shots = Platform.environment['DEVICE_SHOTS'];

void main() {
  late MemoryRife rife;
  late MemoryStore store;
  late MemoryHandheld handheld;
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
    store = MemoryStore();
    handheld = MemoryHandheld();
    addTearDown(handheld.close);
  });

  /// [moves]: signs change as people see it; else at once, as where the system asks for less motion.
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    String language = 'en',
    Brightness brightness = Brightness.light,
    bool browser = false,
    bool extension = false,
    bool player = false,
    bool moves = false,
    bool phone = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher
      ..localesTestValue = [Locale(language)]
      ..platformBrightnessTestValue = brightness
      ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: !moves);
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
          extension: extension,
          handheld: phone ? handheld : null,
          onDownloads: browser ? () {} : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (!player) return;
    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (_shots == null) return;
    await tester.runAsync(() async {
      final image = await (app.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(p.join(_shots!, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  final note = find.byType(PreparationNote), table = find.byType(LevelTable);
  Finder inside(Finder parent, Finder finder) => find.descendant(of: parent, matching: finder);

  /// How many signs of each kind there are.
  Map<Sign, int> signs(WidgetTester tester, Finder parent) {
    final counts = <Sign, int>{};
    for (final sign in tester.widgetList<TimingSign>(inside(parent, find.byType(TimingSign)))) {
      counts.update(sign.sign, (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  Future<void> finish(WidgetTester tester, {double slowdown = 1, Set<String> leftOut = const {}}) async {
    rife.speedTests.last.finishTest(slowdown: slowdown, leftOut: leftOut);
    await tester.pumpAndSettle();
  }

  /// What stands together with a sign for all levels, and whether they keep up.
  Map<String, bool> verdicts(WidgetTester tester) => {
    for (final one in tester.widgetList<Verdict>(inside(table, find.byType(Verdict)))) one.text: ?one.keepsUp,
  };

  testWidgets('everything is there from the start, and nothing moves until it is done', (tester) async {
    await open(tester);
    expect(rife.speedTests, hasLength(1)); // at once
    final places = <Rect>{};
    Future<void> look() async {
      await tester.pumpAndSettle();
      places.add(tester.getRect(table));
      expect(tester.takeException(), isNull);
    }

    await look();
    expect(signs(tester, table), {Sign.waiting: 2 * 12});
    expect(inside(table, find.text('1080 lines, 5 blocks')), findsOneWidget);
    final run = rife.speedTests.last;
    run.compiles({
      'test_picture': [23, 38],
    });
    await look();
    expect(inside(note, find.text('Compiling 23 / 38')), findsOneWidget);
    run.times(0);
    await look();
    expect(inside(note, find.byType(Text)), findsNothing);
    expect(signs(tester, table), {Sign.running: 2, Sign.waiting: 22});
    run.times(3);
    await look();
    expect(signs(tester, table), {Sign.yes: 6, Sign.running: 2, Sign.waiting: 16});
    run.times(9);
    await look();
    await finish(tester);
    await look();
    expect(places, hasLength(1));
    expect(inside(note, find.byType(Text)), findsNothing);
    expect(find.textContaining('Memory 86 GB/s · 4.79 TFLOPS · measured '), findsOneWidget);
  });

  testWidgets('where all levels of a size agree one sign stands with its name, else with the rate', (tester) async {
    await open(tester);
    rife.speedTests.last.times(3);
    await tester.pumpAndSettle();
    expect(verdicts(tester), isEmpty);
    await finish(tester);
    expect(verdicts(tester), {'1080p': true, '60': true}); // 1440p at 60; the rest differs
    expect(find.bySemanticsLabel('All levels keep up at 60 / 120 fps'), findsOneWidget);
    expect(find.bySemanticsLabel('All levels keep up at 60 fps'), findsOneWidget);
    expect(signs(tester, table), {Sign.yes: 1 + 1 + 2 + 3 + 2, Sign.no: 2 + 1 + 2});
    expect(inside(table, find.text('9.5')), findsOneWidget); // the times stay
    // The rates have their place below every size
    for (final text in ['P99 ms', '60', '120']) {
      final heads = inside(table, find.text(text));
      expect(heads, findsNWidgets(3));
      expect({for (var i = 0; i < 3; i++) tester.getRect(heads.at(i)).center.dy}, hasLength(1));
      expect(tester.getRect(heads.first).top, greaterThan(tester.getRect(find.text('1080p')).bottom));
    }
    await tester.tap(find.text('Measure again'));
    await tester.pumpAndSettle();
    expect(verdicts(tester), isEmpty);
    expect(signs(tester, table), {Sign.waiting: 24});
    expect(inside(table, find.text('9.5')), findsOneWidget); // until there is a new one
    await finish(tester, slowdown: 9);
    expect(verdicts(tester), {'1080p': false, '1440p': false, '4K': false});
    expect(find.bySemanticsLabel('No level keeps up at 60 / 120 fps'), findsNWidgets(3));
    expect(signs(tester, table), {Sign.no: 3});
  });

  testWidgets('a level says everything to a screen reader, and what was not timed is pale', (tester) async {
    await open(tester);
    await finish(tester, leftOut: {'2160 480/3', '2160 1080/3'});
    expect(
      find.bySemanticsLabel('720 lines, 4 blocks, 4K, 7.9 ms, 60: Keeps up, 120: Keeps up, Balanced, Quality'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('1080 lines, 4 blocks, 4K, 60: Unknown, 120: Unknown'), findsOneWidget);
    expect(find.byTooltip('Not timed, follows from the other levels'), findsNWidgets(2));
    expect(
      tester.widgetList<TimingSign>(inside(table, find.byType(TimingSign))).where((sign) => sign.pale),
      hasLength(4),
    );
  });

  testWidgets('a sign turns into another one within a quarter of a second', (tester) async {
    await open(tester, moves: true);
    final run = rife.speedTests.last;
    run.times(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(inside(table, find.byType(CircularProgressIndicator)), findsNWidgets(2));
    run.times(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(inside(table, find.byIcon(Icons.check_circle)), findsNWidgets(2)); // it grows
    expect(inside(table, find.byType(CircularProgressIndicator)), findsNWidgets(4)); // and two others begin
    await tester.pump(const Duration(milliseconds: 200));
    expect(inside(table, find.byType(CircularProgressIndicator)), findsNWidgets(2));
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
  });

  testWidgets('the page of the player has one line, while something is not ready', (tester) async {
    await open(tester, player: true);
    expect(note, findsNothing);
    final line = find.byType(PreparationLine);
    String said() => [for (final text in tester.widgetList<Text>(inside(line, find.byType(Text)))) text.data].join(' ');
    final all = [said()];
    final run = rife.speedTests.last;
    for (final step in [
      () => run.compiles({
        'test_picture': [23, 38],
      }),
      () => run.finds(0),
      () => run.finds(1),
      () => run.finds(2),
      () => run.finds(3),
    ]) {
      step();
      await tester.pumpAndSettle();
      all.add(said());
    }
    expect(all, [
      'Smooth Waiting',
      'Smooth Compiling 23 / 38',
      'Smooth Measuring',
      'Balanced Measuring',
      'Quality Measuring',
      '',
    ]);
    await finish(tester);

    store.values = const {};
    await open(tester, player: true);
    rife.speedTests.last.fail('wrong_picture');
    await tester.pumpAndSettle();
    expect(said(), contains('This GPU computes wrong pictures'));
  });

  /// A start at which the GPU turns out to have another speed than when it was measured, by this factor.
  Future<void> another(WidgetTester tester, double slowdown, {String language = 'en'}) async {
    store.values = const {};
    await open(tester, language: language);
    await finish(tester);
    await open(tester, language: language);
    for (var i = 0; i < 2; i++) {
      await finish(tester, slowdown: slowdown);
    }
  }

  for (final (language, slowdown, text) in [
    ('zh', 1.4, 'GPU 比上次测速时慢约 29%，已重新选择级别'),
    ('en', 1.4, 'The GPU is about 29% slower than when last measured; the presets were chosen anew'),
    ('zh', 0.7, 'GPU 比上次测速时快约 43%，已重新选择级别'),
    ('en', 0.7, 'The GPU is about 43% faster than when last measured; the presets were chosen anew'),
  ]) {
    testWidgets('another speed is said once above the table, $language, $slowdown times as long', (tester) async {
      await another(tester, slowdown, language: language);
      expect(inside(note, find.text(text)), findsOneWidget);
      expect(find.textContaining(text), findsOneWidget);
      expect(tester.getRect(note).bottom, lessThanOrEqualTo(tester.getRect(table).top));
      final reasons = find.byTooltip(RegExp('^(常见原因|Usual reasons)'));
      expect(reasons, slowdown > 1 ? findsOneWidget : findsNothing);
      final place = tester.getRect(table);
      await tester.tap(find.text(language == 'en' ? 'Measure again' : '重新测速'));
      await tester.pumpAndSettle();
      expect(find.text(text), findsNothing);
      expect(tester.getRect(table), place);
      expect(rife.speedTests.last.arguments, isNot(contains('extent')));
      await tester.tap(find.text(language == 'en' ? 'Cancel' : '取消'));
      await tester.pumpAndSettle();
      expect(rife.speedTests.last.aborted, isTrue);
    });
  }

  testWidgets('another speed that changes no preset is not said', (tester) async {
    await another(tester, 1.17);
    expect(inside(note, find.byType(Text)), findsNothing);
  });

  testWidgets('the table says what the labels and the empty cells are', (tester) async {
    await open(tester, language: 'zh');
    await finish(tester, leftOut: {'2160 480/3'});
    expect(inside(table, find.text('蓝色标签：补到 60 帧时各预设使用的级别；P99：24 帧补到 60 帧时，99% 的新画面用时不超过该值')), findsOneWidget);
    expect(inside(table, find.text('–')), findsNWidgets(3 * 2 + 1)); // every size has four of the six levels
    expect(find.byTooltip('未测速，预设不使用该级别'), findsNWidgets(7));
    expect(find.byTooltip(RegExp('99%')), findsNWidgets(3));
  });

  testWidgets('a wrong picture, a failure and a missing network are said in the line above the table', (tester) async {
    for (final (code, text) in [
      ('wrong_picture', 'This GPU computes wrong pictures'),
      ('device_failed', 'The GPU ran out of memory or its driver stopped'),
    ]) {
      store.values = const {};
      await open(tester);
      rife.speedTests.last.fail(code);
      await tester.pumpAndSettle();
      expect(inside(note, find.textContaining(text)), findsOneWidget);
    }
    rife.models = [];
    await open(tester);
    expect(inside(note, find.textContaining('The model file is missing')), findsOneWidget);
  });

  testWidgets('a browser says what it knows and starts nothing', (tester) async {
    await open(tester, browser: true);
    await tester.pump(const Duration(seconds: 10));
    expect(rife.speedTests, isEmpty);
    expect(find.text('AMD Radeon 780M'), findsWidgets);
    expect(signs(tester, table), {Sign.unknown: 24});
    await tester.tap(find.text('Measure'));
    await tester.pumpAndSettle();
    await finish(tester);
    expect(verdicts(tester), {'1080p': true, '60': true});
    await open(tester, browser: true); // the next visit
    expect(verdicts(tester), {'1080p': true, '60': true});
  });

  testWidgets('a narrow window shows one size at a time', (tester) async {
    await open(tester, size: const Size(400, 860), phone: true);
    await finish(tester);
    expect(inside(table, find.text('9.5')), findsOneWidget);
    expect(inside(table, find.text('24.5')), findsNothing);
    expect(find.text('1080p'), findsOneWidget); // the button, and no heading that repeats it
    expect(verdicts(tester), {'60': true, '120': true});
    expect(inside(table, find.text('1080 lines, 5 blocks')), findsNothing); // a level of larger videos
    await tester.ensureVisible(find.text('4K'));
    await tester.tap(find.text('4K'));
    await tester.pumpAndSettle();
    expect(inside(table, find.text('9.5')), findsNothing);
    expect(inside(table, find.text('24.5')), findsOneWidget);
    expect(inside(table, find.text('1080 lines, 5 blocks')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final language in ['en', 'zh']) {
    testWidgets('the whole table is seen at once at 1280 x 800 in $language', (tester) async {
      await open(tester, language: language);
      expect(tester.getRect(table).bottom, lessThan(800));
      await finish(tester);
      expect(tester.getRect(table).bottom, lessThan(800));
    });
    for (final width in const [320.0, 360.0, 520.0, 600.0, 750.0, 860.0, 1200.0, 1600.0]) {
      for (final letters in const [1.0, 1.3, 2.0]) {
        testWidgets('it fits and fills $width in $language, letters x $letters', (tester) async {
          for (final (slowdown, extension) in const [(1.0, false), (9.0, true)]) {
            store.values = const {};
            tester.platformDispatcher.textScaleFactorTestValue = letters;
            await open(tester, size: Size(width, 1500), language: language, extension: extension, phone: width < 600);
            tester.platformDispatcher.textScaleFactorTestValue = letters;
            await tester.pumpAndSettle();
            await finish(tester, slowdown: slowdown);
            expect(tester.takeException(), isNull);
            final page = tester.getRect(find.byType(DevicePage)), side = page.width < 720 ? 16 : 28;
            expect(tester.getRect(table).left, page.left + side);
            final lines = tester.getRect(table).width;
            if (page.width < 1000) expect(lines, page.width - 2 * side);
            expect(find.byType(SegmentedButton<int>), lines >= 560 * letters ? findsNothing : anything);
            if (lines < 400) expect(find.byType(SegmentedButton<int>), findsOneWidget);
          }
        });
      }
    }
  }

  if (_shots == null) return;
  for (final (name, size) in [
    ('1280', const Size(1280, 800)),
    ('1920', const Size(1920, 1080)),
    ('400', const Size(400, 860)),
    ('320', const Size(320, 860)),
    ('520', const Size(520, 860)),
    ('600', const Size(600, 800)),
    ('750', const Size(750, 800)),
    ('860', const Size(860, 800)),
  ]) {
    for (final language in ['zh', 'en']) {
      for (final brightness in Brightness.values) {
        testWidgets('pictures: $name $language ${brightness.name}', (tester) async {
          Future<void> at(String state) => shot(tester, 'device_${name}_${language}_${brightness.name}_$state');
          await open(
            tester,
            size: size,
            language: language,
            brightness: brightness,
            moves: true,
            phone: size.width < 600,
          );
          await at('1_idle');
          Future<void> wait() async {
            for (var i = 0; i < 9; i++) {
              await tester.pump(const Duration(milliseconds: 80));
            }
          }

          rife.speedTests.last.times(5);
          await wait();
          await at('2_half');
          rife.speedTests.last.finishTest();
          await wait();
          await at('3_done_mixed');
          await tester.tap(find.text(language == 'en' ? 'Measure again' : '重新测速'));
          await wait();
          rife.speedTests.last.times(2, slowdown: 0.3);
          await wait();
          await at('4_again');
          rife.speedTests.last.finishTest(slowdown: 0.3);
          await wait();
          await at('5_done_all_checks');
          await tester.tap(find.text(language == 'en' ? 'Measure again' : '重新测速'));
          await tester.pump();
          rife.speedTests.last.finishTest(slowdown: 9);
          await wait();
          await at('6_done_all_crosses');
          await tester.tap(find.text(language == 'en' ? 'Tools' : '工具'));
          await wait();
          await shot(tester, 'tools_${name}_${language}_${brightness.name}');
          await tester.tap(find.text(language == 'en' ? 'Settings' : '设置'));
          await wait();
          await shot(tester, 'settings_${name}_${language}_${brightness.name}');
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
  testWidgets('pictures: extension, failure, left out', (tester) async {
    for (final (language, brightness) in [('zh', Brightness.dark), ('en', Brightness.light)]) {
      store.values = const {};
      await open(tester, language: language, brightness: brightness, browser: true, extension: true);
      await finish(tester, leftOut: {'2160 480/3', '2160 1080/3', '1440 480/3'});
      await shot(tester, 'extension_$language');
    }
    store.values = const {};
    await open(tester, language: 'zh', brightness: Brightness.dark);
    rife.speedTests.last.fail('device_failed');
    await tester.pumpAndSettle();
    await shot(tester, 'failure_zh');
  });
  testWidgets('pictures: another speed', (tester) async {
    for (final language in ['zh', 'en']) {
      await another(tester, 1.4, language: language);
      await shot(tester, 'change_$language');
    }
  });
  testWidgets('pictures: a sign that changes', (tester) async {
    await open(tester, language: 'zh', brightness: Brightness.dark, moves: true);
    rife.speedTests.last.times(3);
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    var n = 0;
    Future<void> film(int frames) async {
      for (var i = 0; i < frames; i++) {
        await shot(tester, 'film_${'${n++}'.padLeft(2, '0')}');
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    await film(6);
    rife.speedTests.last.times(4); // the last of 1080p, whose signs become one
    await tester.pump();
    await film(16);
    await tester.pumpWidget(const SizedBox());
  });
}
