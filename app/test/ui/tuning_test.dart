import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';

import '../support/contract.dart' as contract;
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

void main() {
  const hint = 'Tune once: up to a few percent faster';
  late MemoryRife rife;
  late MemoryStore store;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    store = MemoryStore();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1200, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(
        key: UniqueKey(), // the program starts again
        rife: rife,
        files: PinnedFiles(),
        player: MemoryPlayer(),
        window: MemoryWindow(),
        preferences: await Preferences.load(store),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// As it is after the first start: the reminder waits for the speed test.
  Future<void> openMeasured(WidgetTester tester) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 3));
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Json tuned({bool current = true, double after = 1.9}) => {
    'current': current,
    'items': [
      if (current)
        for (final (lines, before) in [(1080, 2.0), (2160, 8.0)])
          {'width': 1920, 'height': lines, 'level': 'all/4', 'before_ms': before, 'after_ms': before * after / 2},
    ],
  };

  testWidgets('one line reminds of it, until somebody closes it', (tester) async {
    await openMeasured(tester);
    expect(find.text(hint), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
    await open(tester);
    expect(find.text(hint), findsNothing);
  });

  for (final current in [true, false]) {
    testWidgets('nothing reminds where it has run, ${current ? 'now' : 'with another driver'}', (tester) async {
      rife.tuned = tuned(current: current);
      await openMeasured(tester);
      expect(find.text(hint), findsNothing);
    });
  }

  testWidgets('from the reminder to the result and back to the default', (tester) async {
    await openMeasured(tester);
    await tap(tester, 'Settings');
    await tap(tester, 'Tune');
    final run = rife.runs.single;
    expect(run.action, 'device.tune');
    expect(run.arguments, {'model': contract.lists['model.list']!.first['id'], 'device': '0'});
    run.onProgress!((fraction: 0.4, remaining: null));
    await tester.pump();
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.4);
    rife.tuned = tuned();
    final tests = rife.speedTests.length;
    run.done();
    await tester.pumpAndSettle();
    expect(rife.speedTests, hasLength(tests + 1)); // the presets have other times now
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(
      find.text(
        '1080p All lines, 5 blocks: 2.00 → 1.90 ms per new frame  ·  4K All lines, 5 blocks: 8.00 → 7.60 ms per new frame',
      ),
      findsOneWidget,
    );
    await tap(tester, 'Back to default');
    await tester.pumpAndSettle();
    expect(find.textContaining('ms per new frame'), findsNothing);
    expect(find.text('Tune'), findsOneWidget);
  });

  for (final (said, result) in [
    ('Done: the default is the fastest here already.', tuned(after: 2)),
    ('The driver or RIFE Kit has changed, so the earlier result is not used any more.', tuned(current: false)),
  ]) {
    testWidgets('the settings say: $said', (tester) async {
      rife.tuned = result;
      await open(tester);
      await tap(tester, 'Settings');
      expect(find.text(said), findsOneWidget);
      expect(find.text('Back to default'), findsNothing);
    });
  }

  testWidgets('there is nothing to tune where the processor computes', (tester) async {
    rife.devices = [contract.processor];
    await openMeasured(tester);
    expect(find.text(hint), findsNothing);
    await tap(tester, 'Settings');
    expect(find.text('Tuning for this GPU'), findsNothing);
  });

  testWidgets('a busy GPU is said, a cancelled run is not', (tester) async {
    await open(tester);
    await tap(tester, 'Settings');
    await tap(tester, 'Tune');
    rife.runs.last.fail('device_busy');
    await tester.pumpAndSettle();
    expect(find.textContaining('Other programs are using the GPU'), findsOneWidget);
    await tap(tester, 'Tune');
    await tap(tester, 'Cancel');
    await tester.pumpAndSettle();
    expect(rife.runs.last.aborted, isTrue);
    expect(find.textContaining('Other programs'), findsNothing);
    expect(find.text('Tune'), findsOneWidget);
  });

  testWidgets('the player ends it', (tester) async {
    await open(tester);
    await tap(tester, 'Settings');
    await tap(tester, 'Tune');
    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pump();
    expect(rife.runs.single.aborted, isTrue);
    await tester.pumpAndSettle(const Duration(seconds: 4));
  });
}
