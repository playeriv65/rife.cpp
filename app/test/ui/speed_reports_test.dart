// The question under the results of a speed test: nothing leaves before a yes, and what leaves is what is shown.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/state/log.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/device_page.dart';

import '../support/memory_log.dart';
import '../support/memory_player.dart';
import '../support/memory_reports.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

void main() {
  late MemoryRife rife;
  late MemoryReports reports;
  late MemoryStore store;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    reports = MemoryReports();
    store = MemoryStore();
  });

  Future<void> tap(WidgetTester tester, Object what) async {
    final found = what is IconData ? find.byIcon(what) : find.text(what as String);
    await tester.ensureVisible(found);
    await tester.pumpAndSettle();
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  /// A start of the program, on the page about the device.
  Future<void> start(WidgetTester tester, {Size size = const Size(1200, 2000), bool address = true}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(
        key: UniqueKey(),
        log: Log(MemoryLog()),
        reports: address ? reports : null,
        platform: 'windows',
        system: 'windows 11',
        rife: rife,
        files: PinnedFiles(),
        player: MemoryPlayer(),
        window: MemoryWindow(),
        preferences: await Preferences.load(store),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, Icons.memory);
  }

  Future<void> finish(WidgetTester tester, {bool settled = true}) async {
    rife.speedTests.last.finishTest(settled: settled);
    await tester.pumpAndSettle();
  }

  Future<void> again(WidgetTester tester) async {
    await tap(tester, 'Measure again');
    await finish(tester);
  }

  const question = 'Send these results to us, to help make it faster?';

  testWidgets('nothing leaves without a yes, and a no is kept', (tester) async {
    await start(tester);
    expect(find.text(question), findsNothing);
    await finish(tester);
    expect(find.text(question), findsOneWidget);
    await again(tester);
    expect(reports.speeds, isEmpty);
    await tap(tester, 'No thanks');
    expect(find.text(question), findsNothing);
    await again(tester);
    await start(tester);
    await finish(tester); // a brief look
    await again(tester);
    expect(find.text(question), findsNothing);
    expect(reports.speeds, isEmpty);
    expect(reports.sent, isEmpty);
  });

  testWidgets('a yes sends this one and every later whole test, also after a new start', (tester) async {
    await start(tester);
    await finish(tester);
    await tap(tester, 'Send');
    expect(reports.speeds, hasLength(1));
    expect(find.text(question), findsNothing);
    await again(tester);
    expect(reports.speeds, hasLength(2));
    await start(tester);
    await finish(tester); // a brief look at the start
    expect(rife.speedTests.last.arguments['extent'], 'brief');
    expect(reports.speeds, hasLength(2));
    await again(tester);
    expect(reports.speeds, hasLength(3));
    expect(reports.sent, isEmpty);
  });

  testWidgets('without the tick only this one', (tester) async {
    await start(tester);
    await finish(tester);
    await tap(tester, 'Send automatically from now on');
    await tap(tester, 'Send');
    expect(reports.speeds, hasLength(1));
    await start(tester);
    await finish(tester); // a brief look
    expect(find.text(question), findsNothing, reason: 'these results are there already');
    await again(tester);
    expect(reports.speeds, hasLength(1));
    expect(find.text(question), findsOneWidget);
  });

  testWidgets('only this, and it is what is shown', (tester) async {
    await start(tester);
    await finish(tester, settled: false);
    await tap(tester, 'See what is sent');
    final shown = tester.widget<SelectableText>(find.byType(SelectableText)).data!;
    await tap(tester, 'Close');
    expect(reports.speeds, isEmpty);
    await tap(tester, 'Send');
    final sent = reports.speeds.single;
    expect(jsonDecode(shown), sent);
    expect(sent.keys.toSet(), {
      ...{'format', 'kind', 'platform', 'system', 'program', 'engine', 'model', 'device', 'driver'},
      ...{'features', 'sizes', 'rates', 'settled', 'busy'},
    });
    expect(sent['kind'], 'speed');
    expect(sent['settled'], false);
    final item = ((sent['sizes']! as List).first as Map)['items'] as List;
    expect((item.first as Map).keys, ['level', 'gpu_mean_ms', 'gpu_p99_ms']);
    expect(jsonEncode(sent), isNot(contains('uuid')));
  });

  testWidgets('what cannot be sent disturbs nobody', (tester) async {
    await start(tester);
    await finish(tester);
    reports.failure = 'no_connection';
    await tap(tester, 'Send');
    await again(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text(question), findsNothing);
    reports.failure = null;
    await again(tester);
    expect(reports.speeds, hasLength(1));
  });

  testWidgets('the switch in the settings', (tester) async {
    await start(tester);
    await finish(tester);
    SwitchListTile shown() => tester.widget(find.widgetWithText(SwitchListTile, 'Send speed test results'));
    await tap(tester, Icons.settings_outlined);
    expect(shown().value, isFalse);
    await tap(tester, 'Send speed test results');
    expect(shown().value, isTrue);
    expect(reports.speeds, isEmpty, reason: 'only from the next test on');
    await tap(tester, 'See what is sent');
    await tap(tester, 'Close');
    await tap(tester, Icons.memory);
    await again(tester);
    expect(reports.speeds, hasLength(1));
    await tap(tester, Icons.settings_outlined);
    await tap(tester, 'Send speed test results');
    await tap(tester, Icons.memory);
    await again(tester);
    expect(reports.speeds, hasLength(1));
    expect(find.text(question), findsNothing, reason: 'switched off is a no');
  });

  testWidgets('on a phone, and in a program without an address', (tester) async {
    await start(tester, size: const Size(360, 640));
    await finish(tester);
    await tester.scrollUntilVisible(
      find.text(question),
      200,
      scrollable: find.descendant(of: find.byType(DevicePage), matching: find.byType(Scrollable)).first,
    );
    await tap(tester, 'Send');
    expect(reports.speeds, hasLength(1));
    store = MemoryStore();
    await start(tester, address: false);
    await finish(tester);
    expect(find.text(question), findsNothing);
    await tap(tester, Icons.settings_outlined);
    expect(find.text('Send speed test results'), findsNothing);
  });
}
