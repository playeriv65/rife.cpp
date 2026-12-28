import 'dart:ui';

import 'package:flutter/material.dart';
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
    await tester.tap(find.text(language == 'en' ? 'Tools' : '工具'));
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
    await tap(tester, 'For editing (ProRes)');
    await tap(tester, 'RIFE nightly 2026-12-22, unfinished');
    await tap(tester, '720 lines, 5 blocks');
    files.next = ['/v/a.mp4', '/v/b.mp4'];
    await tap(tester, 'Choose files');
    expect(rife.runs.single.action, 'video.interpolate');
    expect(rife.runs.single.arguments, {
      'input': '/v/a.mp4',
      'fps': '4x',
      'format': 'editing',
      'model': 'nightly',
      'level': '720/4',
    });
    expect(find.text('Waiting'), findsOneWidget);

    rife.runs.single.onNotKept!(['alpha', '4:4:4', '12 bit', 'HDR metadata', 'HDR10+', 'Dolby Vision']);
    await settle(tester);
    const lost = 'Not kept: transparency, 4:4:4 colour, 12 bits per colour, HDR metadata, HDR10+, Dolby Vision';
    expect(find.text(lost), findsOneWidget);
    rife.runs.single.finish('/v/a_96fps.mp4');
    await settle(tester);
    expect(find.text('0:06 · 12.5 MB'), findsOneWidget);
    expect(find.text(lost), findsOneWidget);
    await tap(tester, 'Open folder');
    expect(files.shown, ['/v/a_96fps.mp4']);
  });

  testWidgets('a fast screen offers its rate, and 120', (tester) async {
    addTearDown(tester.view.display.reset);
    for (final (rate, offered) in [
      (60.0, <String>[]),
      (119.88, ['Screen, 120 fps']),
      (165.0, ['120 fps', 'Screen, 165 fps']),
    ]) {
      await tester.pumpWidget(const SizedBox());
      tester.view.display.refreshRate = rate;
      await open(tester);
      for (final label in ['120 fps', 'Screen, 120 fps', 'Screen, 165 fps']) {
        expect(find.text(label), offered.contains(label) ? findsOneWidget : findsNothing);
      }
    }
    await tap(tester, '120 fps');
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '120 fps')).selected, isTrue);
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
    expect(find.text('结果文件已存在。'), findsOneWidget);
    await tap(tester, '替换');
    expect(rife.runs.last.replace, isTrue);
    rife.runs.last.fail('ffmpeg_failed');
    await tester.pumpAndSettle();
    expect(find.text('message of ffmpeg_failed'), findsOneWidget);
  });

  testWidgets('the running jobs are counted beside every page', (tester) async {
    await open(tester);
    files.next = ['/v/a.mp4', '/v/b.mp4'];
    await tap(tester, 'Choose files');
    await tap(tester, 'Settings');
    expect(find.descendant(of: find.byType(Badge), matching: find.text('2')), findsOneWidget);
    rife.runs.first.finish('/v/a_60fps.mp4');
    await settle(tester);
    expect(find.descendant(of: find.byType(Badge), matching: find.text('1')), findsOneWidget);
    rife.runs.last.finish('/v/b_60fps.mp4');
    await settle(tester);
    expect(find.descendant(of: find.byType(Badge), matching: find.byType(Text)), findsNothing);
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
    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    expect(find.text('The program rife is not beside this one.'), findsOneWidget);
  });

  for (final language in ['en', 'zh']) {
    for (final size in const [Size(960, 720), Size(600, 480)]) {
      testWidgets('every page fits $size in $language', (tester) async {
        await open(tester, language: language, size: size);
        files.next = ['/v/${'a long name ' * 10}.mp4', '/v/b.mp4'];
        await tester.scrollUntilVisible(
          find.byType(FilledButton),
          100,
          scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
        );
        await tester.ensureVisible(find.byType(FilledButton));
        await tester.pump();
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        rife.runs.last.onProgress!((fraction: 0.3, remaining: const Duration(minutes: 3)));
        for (final icon in [Icons.slow_motion_video, Icons.compare]) {
          await tester.tap(find.byIcon(Icons.arrow_back));
          await settle(tester);
          expect(find.byType(LinearProgressIndicator), findsWidgets); // the queue stays
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.byIcon(icon));
          await tester.pump();
          await tester.tap(find.byIcon(icon));
          await settle(tester);
          if (icon == Icons.compare) {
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
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  }) => throw const RifeException('program_missing', '');
}
