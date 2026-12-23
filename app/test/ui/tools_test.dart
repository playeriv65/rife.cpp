import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/options_form.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

void main() {
  late MemoryRife rife;
  late MemoryPlayer player;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    player = MemoryPlayer();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1200, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      PanelApp(
        rife: rife,
        files: PinnedFiles(),
        player: player,
        window: MemoryWindow(),
        preferences: await Preferences.load(MemoryStore()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  /// As the system tells it, to all targets.
  Future<void> drag(WidgetTester tester, String method, Object arguments) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'desktop_drop',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await tester.pump();
  }

  /// The messages differ between the systems: GTK says that the drag has left before it says what was dropped.
  Future<void> drop(WidgetTester tester, Offset at) async {
    await drag(tester, 'entered', [at.dx, at.dy]);
    await drag(tester, 'updated', [at.dx, at.dy]);
    expect(tester.widgetList<Card>(find.byType(Card)).where((card) => card.color != null), hasLength(1));
    if (Platform.isLinux) {
      await drag(tester, 'exited', const <double>[]);
      await drag(tester, 'performOperation_linux', [
        'file:///v/a.mp4',
        [at.dx, at.dy],
      ]);
    } else {
      await drag(tester, 'performOperation', ['/v/a.mp4']);
    }
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // a progress bar moves
    }
  }

  testWidgets('the program begins with three tools, and each has a way back', (tester) async {
    await open(tester);
    for (final (tool, sign) in [
      ('Frame interpolation', find.byType(OptionsForm)),
      ('Slow motion', find.text('Slowdown')),
      ('Compare', find.text('Original')),
    ]) {
      expect(sign, findsNothing);
      await tap(tester, tool);
      expect(sign, findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
    }
    await tap(tester, 'Slow motion');
    await tap(tester, 'Tools'); // goes back too
    expect(find.text('Frame interpolation'), findsOneWidget);
  });

  testWidgets('settings are at the bottom', (tester) async {
    await open(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect([top('Tools'), top('Player'), top('This device')], everyElement(lessThan(250)));
    expect(top('Settings'), greaterThan(640));
  });

  testWidgets('a video goes to the tool that it is dropped on', (tester) async {
    await open(tester);
    await drop(tester, tester.getCenter(find.text('Slow motion')));
    expect(rife.runs.single.action, 'video.slow_motion');
    expect(rife.runs.single.arguments['input'], '/v/a.mp4');
    expect(find.text('Slowdown'), findsOneWidget);
  });

  testWidgets('beside the tools it gets new frames', (tester) async {
    await open(tester);
    await drop(tester, const Offset(1190, 600));
    expect(rife.runs.single.action, 'video.interpolate');
  });

  testWidgets('says that the device is not measured, until it is', (tester) async {
    await open(tester);
    expect(find.text('This device is not measured yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Measuring, about 20 seconds'), findsOneWidget);
    await tap(tester, 'Cancel');
    await tap(tester, 'Measure');
    for (var i = 0; i < 2; i++) {
      rife.speedTests.last.finishTest();
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('easur'), findsNothing);
  });

  testWidgets('a window that closes ends the measurement', (tester) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    final test = rife.speedTests.single;
    await tester.pumpWidget(const SizedBox());
    test.onProgress!((fraction: 0.5, remaining: null)); // was under way
    await tester.pump();
    expect(test.aborted, isTrue);
  });

  testWidgets('says that there is no GPU', (tester) async {
    rife.failing.add('device.list');
    await open(tester);
    expect(find.textContaining('No GPU with Vulkan was found'), findsOneWidget);
  });
}
