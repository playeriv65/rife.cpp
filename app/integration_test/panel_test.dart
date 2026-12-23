// The panel with real videos and real processes; the program is the one RIFE_PROGRAM names, else the stand-in of the tests:
//   RIFE_FFMPEG=... xvfb-run flutter test integration_test -d linux
// PANEL_SHOTS names a folder for screenshots, PANEL_CLIP a video for them.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/process_rife.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';

import '../test/support/memory_player.dart';
import '../test/support/pinned_files.dart';
import '../test/support/programs.dart';

final _shots = Platform.environment['PANEL_SHOTS'];

Future<void> _shot(WidgetTester tester, String name) async {
  if (_shots == null) return;
  for (final (language, brightness) in const [
    ('en', Brightness.light),
    ('zh', Brightness.dark),
    ('zh', Brightness.light),
  ]) {
    tester.platformDispatcher
      ..localesTestValue = [Locale(language)]
      ..platformBrightnessTestValue = brightness;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50)); // the colours change gradually
    }
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    final image = await layer.toImage(tester.binding.renderViews.single.paintBounds);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File(p.join(_shots!, '${name}_${language}_${brightness.name}.png')).writeAsBytesSync(png!.buffer.asUint8List());
  }
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  final watch = Stopwatch()..start();
  while (finder.evaluate().isEmpty) {
    if (watch.elapsed > const Duration(minutes: 1)) fail('$finder did not appear within a minute');
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late String clip;
  late PinnedFiles files;
  late Preferences preferences;

  setUp(() async {
    preferences = await Preferences.load(MemoryStore());
    folder = Directory.systemTemp.createTempSync('panel');
    clip = p.join(folder.path, 'clip.mp4');
    // three seconds at 24 fps with sound, a key frame every two seconds
    File(Platform.environment['PANEL_CLIP'] ?? p.absolute('test', 'data', 'clip.mp4')).copySync(clip);
    files = PinnedFiles();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  /// Closes the page, so that the programs that read its pictures end and let go of the files.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  Future<void> open(WidgetTester tester, String program) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    await tester.pumpWidget(
      PanelApp(
        rife: ProcessRife(program),
        files: files,
        player: MemoryPlayer(),
        window: MemoryWindow(),
        preferences: preferences,
      ),
    );
    await _pumpUntil(tester, find.byIcon(Icons.animation));
    await tester.tap(find.byIcon(Icons.animation));
    await tester.pump(); // the page before has a button with the same text
    await _pumpUntil(tester, find.text('选择文件'));
  }

  List<String> written() => [for (final file in folder.listSync()) p.basename(file.path)]..sort();

  testWidgets('the program begins with the device and its speed', (tester) async {
    await open(tester, await fakeRife());
    await tester.tap(find.byIcon(Icons.memory));
    await _pumpUntil(tester, find.text('4K'));
    await _shot(tester, 'device');
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pump(const Duration(milliseconds: 300));
    await _shot(tester, 'device_facts');
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump(const Duration(milliseconds: 300));
    await _shot(tester, 'settings');
    await close(tester);
  });

  testWidgets('a clip becomes a 60 fps file beside it, is compared and cut', (tester) async {
    await open(tester, Platform.environment['RIFE_PROGRAM'] ?? await fakeRife());
    files.next = [clip];
    await tester.tap(find.text('选择文件'));
    await _pumpUntil(tester, find.text('clip_60fps.mp4'));
    expect(written(), ['clip.mp4', 'clip_60fps.mp4']);

    await tester.tap(find.widgetWithText(TextButton, '对比'));
    await _pumpUntil(tester, find.byTooltip('播放'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('播放'));
    await _pumpUntil(tester, find.textContaining('0:01.'));
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 300));
    await _shot(tester, 'compare_divider');
    await tester.tap(find.byTooltip('并排'));
    await tester.pump(const Duration(seconds: 1));
    await _shot(tester, 'compare_side_by_side');

    await tester.tap(find.text('剪切'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('选择文件'));
    await _pumpUntil(tester, find.text('无损复制'));
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await _pumpUntil(tester, find.textContaining('会重新编码'));
    await tester.pump(const Duration(seconds: 1));
    await _shot(tester, 'cut');
    await tester.tap(find.textContaining('则无损'));
    await _pumpUntil(tester, find.text('无损复制'));
    await tester.tap(find.widgetWithText(FilledButton, '剪切'));
    await _pumpUntil(tester, find.text('clip_cut.mp4'));
    expect(written(), ['clip.mp4', 'clip_60fps.mp4', 'clip_cut.mp4']);
    await close(tester);
  });

  testWidgets('the queue goes on after a cancelled and a failed job', (tester) async {
    await open(tester, await fakeRife());
    await _shot(tester, 'empty');
    final slow = p.join(folder.path, 'slow.mp4');
    File(slow).createSync();
    files.next = [clip, slow, p.join(folder.path, 'fail-device_failed.mp4')];
    await tester.tap(find.text('选择文件'));
    await _pumpUntil(tester, find.text('clip_60fps.mp4'));
    await _pumpUntil(tester, find.textContaining('剩余'));
    await _shot(tester, 'queue');
    await tester.tap(find.byTooltip('取消'));
    await _pumpUntil(tester, find.textContaining('显存不足'));
    expect(written(), ['clip.mp4', 'clip_60fps.mp4', 'slow.mp4']);

    await tester.tap(find.text('慢动作'));
    await _shot(tester, 'slow_motion');
    await tester.tap(find.text('压缩'));
    await _shot(tester, 'compress');
    await close(tester);
  });
}
