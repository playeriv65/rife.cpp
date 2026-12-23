import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/ports/rife.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

void main() {
  late MemoryRife rife;
  late PinnedFiles files;
  late Preferences preferences;
  setUpAll(loadRoboto);
  setUp(() async {
    preferences = await Preferences.load(MemoryStore());
    rife = MemoryRife();
    files = PinnedFiles();
  });

  Future<void> open(WidgetTester tester, {String language = 'en', Size size = const Size(960, 720)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = [Locale(language)];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(rife: rife, files: files, player: MemoryPlayer(), window: MemoryWindow(), preferences: preferences),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.animation));
    await tester.pumpAndSettle();
  }

  /// Like pumpAndSettle, which does not return while a progress bar moves.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  testWidgets('chosen files run with the chosen options', (tester) async {
    await open(tester);
    await tap(tester, '4×');
    await tap(tester, 'nightly-20261222, unfinished');
    await tap(tester, 'Fast');
    files.next = ['/v/a.mp4', '/v/b.mp4'];
    await tap(tester, 'Choose files');
    expect(rife.runs.single.action, 'video.interpolate');
    expect(rife.runs.single.arguments, {
      'input': '/v/a.mp4',
      'fps': '4x',
      'model': 'nightly',
      'quality': 'fast',
      'device': '0',
    });
    expect(find.text('Waiting'), findsOneWidget);

    rife.runs.single.finish('/v/a_96fps.mp4');
    await settle(tester);
    expect(find.text('0:06 · 12.5 MB'), findsOneWidget);
    await tap(tester, 'Open folder');
    expect(files.shown, ['/v/a_96fps.mp4']);
  });

  testWidgets('the rate of the screen is offered', (tester) async {
    tester.view.display.refreshRate = 165;
    addTearDown(tester.view.display.reset);
    await open(tester);
    await tap(tester, 'Screen, 165 fps');
    files.next = ['/v/a.mp4'];
    await tap(tester, 'Choose files');
    expect(rife.runs.single.arguments['fps'], '165');
  });

  testWidgets('a failure says why, and an existing result can be replaced', (tester) async {
    await open(tester, language: 'zh');
    files.next = ['/v/a.mp4'];
    await tap(tester, '选择文件');
    rife.runs.single.fail('output_exists');
    await tester.pumpAndSettle();
    expect(find.text('结果文件已经存在。'), findsOneWidget);
    await tap(tester, '替换');
    expect(rife.runs.last.replace, isTrue);
    rife.runs.last.fail('ffmpeg_failed');
    await tester.pumpAndSettle();
    expect(find.text('message of ffmpeg_failed'), findsOneWidget);
  });

  testWidgets('a size limit replaces the quality', (tester) async {
    await open(tester);
    await tap(tester, 'Compress');
    expect(find.text('Quality'), findsOneWidget);
    await tap(tester, '25 MB');
    expect(find.text('Quality'), findsNothing);
    await tap(tester, 'None');
    expect(find.text('Quality'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '40');
    await tap(tester, '100 MB');
    expect(find.text('40'), findsNothing);
    await tester.enterText(find.byType(TextField), '19.5');
    files.next = ['/v/a.mp4'];
    await tap(tester, 'Choose files');
    expect(rife.runs.single.arguments, {'input': '/v/a.mp4', 'codec': 'h264', 'size_mb': 19.5});
  });

  testWidgets('a cut says what is encoded and offers the key frame', (tester) async {
    await open(tester);
    await tap(tester, 'Cut');
    files.next = ['/v/a.mp4'];
    await tap(tester, 'Choose file');
    expect(find.text('Copied without loss'), findsOneWidget);

    rife.cutPlan = {'encoded_s': 1.5, 'key_frame_s': 0};
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('1.5 s will be encoded again'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Cut'));
    await tester.pump();
    expect(rife.runs.single.arguments['start_s'], closeTo(1 / 24, 1e-6));
    expect(rife.runs.single.arguments['end_s'], 3);

    rife.cutPlan = {'encoded_s': 0, 'key_frame_s': 0};
    await tap(tester, 'Start at 0:00.00 for a copy without loss');
    expect(find.text('Copied without loss'), findsOneWidget);
  });

  testWidgets('closing the window cancels the running job', (tester) async {
    await open(tester);
    files.next = ['/v/a.mp4', '/v/b.mp4'];
    await tap(tester, 'Choose files');
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    expect(rife.runs.single.aborted, isTrue);
  });

  testWidgets('a program that is missing is named', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(
        rife: _NoProgram(),
        files: files,
        player: MemoryPlayer(),
        window: MemoryWindow(),
        preferences: preferences,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('The program rife is not beside this one.'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.play_circle_outline));
    await tester.pumpAndSettle();
    expect(find.text('Drop a video here'), findsOneWidget); // playing needs no rife
    await tester.tap(find.byIcon(Icons.animation));
    await tester.pumpAndSettle();
    expect(find.text('The program rife is not beside this one.'), findsOneWidget);
  });

  for (final language in ['en', 'zh']) {
    for (final size in const [Size(960, 720), Size(600, 480)]) {
      testWidgets('every page fits $size in $language', (tester) async {
        await open(tester, language: language, size: size);
        files.next = ['/v/${'a long name ' * 10}.mp4', '/v/b.mp4'];
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        rife.runs.last.onProgress!((fraction: 0.3, remaining: const Duration(minutes: 3)));
        for (final icon in [Icons.slow_motion_video, Icons.compress, Icons.content_cut, Icons.compare]) {
          await tester.tap(find.byIcon(icon).first);
          await settle(tester);
          if (icon == Icons.content_cut || icon == Icons.compare) {
            final buttons = find.byType(FilledButton);
            for (var i = 0, n = buttons.evaluate().length; i < n; i++) {
              await tester.tap(buttons.at(i));
              await settle(tester);
            }
          }
          expect(tester.takeException(), isNull);
        }
        expect(find.byType(Slider), findsOneWidget);
        rife.runs.last.fail('device_failed');
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }
}

class _NoProgram extends MemoryRife {
  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool dryRun = false,
    bool replace = false,
    void Function(RunProgress)? onProgress,
    Future<void>? abort,
  }) => throw const RifeException('program_missing', '');
}
