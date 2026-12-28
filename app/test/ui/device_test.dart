import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/model/device.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/device_page.dart';
import 'package:rife_panel/src/ui/labels.dart';

import '../support/contract.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

void main() {
  late MemoryRife rife;
  late MemoryPlayer player;
  late MemoryStore store;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    player = MemoryPlayer();
    store = MemoryStore();
  });

  Future<void> open(
    WidgetTester tester, {
    String language = 'en',
    Size size = const Size(1200, 1500),
    String? video,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = [Locale(language)];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(
        rife: rife,
        files: PinnedFiles(),
        player: player,
        window: MemoryWindow(),
        preferences: await Preferences.load(store),
        video: video,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  /// Lets the speed test come to its end.
  Future<void> measure(WidgetTester tester) async {
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
  }

  testWidgets('the device is measured once', (tester) async {
    await open(tester);
    expect(find.text('AMD Radeon 780M'), findsWidgets);
    expect(find.text('Computes on the matrix units (16x16x16), the fastest way.'), findsOneWidget);
    expect(find.text('16x16x16  ·  Optional'), findsOneWidget);
    expect(find.text('7.9 GB, shared'), findsOneWidget);
    expect(find.text('Measuring, about 15 seconds'), findsOneWidget);
    await measure(tester);
    expect(find.text('64.3 GB/s'), findsOneWidget);
    expect(find.text('12.2 TOPS'), findsOneWidget);
    expect(find.text('2252 MHz'), findsOneWidget);
    expect(find.byTooltip('Mean 1.8 ms, 549 new frames per second'), findsWidgets); // the fastest at 1080p

    // The next start knows it
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.text('64.3 GB/s'), findsOneWidget);
    expect(rife.speedTests.last.arguments['extent'], 'brief');
    rife.speedTests.last.finishTest(slowdown: 1.1);
    await tester.pumpAndSettle();
    expect(find.text('78.2 GB/s'), findsOneWidget); // reading memory, as it is now
    expect(find.text('64.3 GB/s'), findsOneWidget);
    expect(find.text('2.9'), findsWidgets);
    expect(rife.speedTests, hasLength(2));
    await tap(tester, 'Measure again');
    expect(rife.speedTests, hasLength(3));
    expect(find.text('2.9'), findsWidgets); // until there is something new
    await tap(tester, 'Cancel');
    expect(rife.speedTests.last.aborted, isTrue);
    await tap(tester, 'Measure again'); // as often as one likes
    expect(rife.speedTests, hasLength(4));
  });

  testWidgets('the page is about the processor where it replaces a GPU', (tester) async {
    rife.devices.add(processor);
    await open(tester);
    rife.speedTests.last.finishTest(onProcessor: true);
    await tester.pumpAndSettle();
    expect(find.text('Computed by the processor, slower than a GPU and with more power.'), findsOneWidget);
    expect(find.text('Device'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'AMD Radeon 780M'));
    await tester.pumpAndSettle();
    expect(find.text('Computed by the processor, slower than a GPU and with more power.'), findsNothing);
  });

  testWidgets('another GPU says what it lacks', (tester) async {
    await open(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'NVIDIA GeForce GTX 750'));
    await tester.pumpAndSettle();
    expect(find.text('RIFE cannot run here: the driver has no storageBuffer16BitAccess'), findsOneWidget);
    expect(find.text('Missing'), findsOneWidget);
    expect(find.text('Measure'), findsNothing);
  });

  test('the features of the processor have names', () {
    final features = Device.fromJson(describe('cpu')).features;
    for (final (language, names) in [
      ('zh', ['256 位向量', '核心']),
      ('en', ['256-bit vectors', 'Cores']),
    ]) {
      expect([for (final feature in features) featureLabel(lookupL10n(Locale(language)), feature)], names);
    }
  });

  test('a GPU without 16-bit arithmetic computes with 32', () {
    final json = {...describe('0'), 'kernels': 'plain'};
    json['features'] = [
      {'id': 'fp16', 'name': '', 'technical': 'shaderFloat16', 'value': '', 'present': false, 'use': 'not_used'},
    ];
    expect(pathText(lookupL10n(const Locale('en')), Device.fromJson(json)), contains('plain 32-bit arithmetic'));
  });

  test('a phone says whether its NPU computes too', () {
    Device phone(String use) => Device.fromJson({
      ...describe('0'),
      'features': [
        {
          'id': 'dsp',
          'name': 'NPU',
          'technical': 'Hexagon',
          'value': 'v81, 8 MB',
          'present': true,
          'use': use,
          if (use == 'not_used') 'why': 'the DSP does not work',
        },
      ],
    });
    for (final (language, both, alone) in [
      ('zh', 'GPU 和 NPU 一起计算，速度最快。', '仅使用 GPU 计算，未使用 NPU。'),
      (
        'en',
        'Computes on the GPU and the NPU together, the fastest way.',
        'Computes on the GPU alone, without the NPU.',
      ),
    ]) {
      final l10n = lookupL10n(Locale(language));
      expect(
        [
          for (final use in ['used', 'not_used']) pathText(l10n, phone(use)),
        ],
        [both, alone],
      );
    }
    expect([phone('used').whyNoNpu, phone('not_used').whyNoNpu], [null, 'the DSP does not work']);
  });

  testWidgets('the text for an issue has everything', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await open(tester, language: 'zh');
    await measure(tester);
    await tap(tester, '复制为文本');
    expect(copied, contains('**AMD Radeon 780M** (integrated, 7.9 GB)'));
    expect(copied, contains('- driver AMD 26.10.1, Vulkan 1.4.335'));
    expect(copied, contains('| matrix (VK_KHR_cooperative_matrix, fp16) | yes | 16x16x16 | used |'));
    expect(copied, contains('| write_gb_s | 64.3 |'));
    expect(copied, contains('| 720/4 | 6.6 | 9.5 | 150 | yes | yes |'));
    expect(copied, contains('- 120 fps: smooth 360/3, balanced 480/3, quality 720/3'));
    await tap(tester, '重新测速');
    rife.speedTests.last.fail('internal');
    await tester.pumpAndSettle();
    await tap(tester, '复制为文本');
    expect(copied, contains('- the test failed: message of internal'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a video that is dropped on this page plays, and one from the start has the player', (tester) async {
    await open(tester);
    tester.widget<DropTarget>(find.byType(DropTarget)).onDragDone!(
      DropDoneDetails(files: [DropItemFile('/v/a.mkv')], localPosition: Offset.zero, globalPosition: Offset.zero),
    );
    await tester.pumpAndSettle();
    expect(player.opened.single.address, '/v/a.mkv');
    expect(find.byType(DevicePage), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await open(tester, video: '/v/b.mkv');
    expect(player.opened.last.address, '/v/b.mkv');
    expect(find.byType(DevicePage), findsNothing);
  });

  for (final language in ['en', 'zh']) {
    testWidgets('fits a small window in $language', (tester) async {
      await open(tester, language: language, size: const Size(600, 480));
      await measure(tester);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
