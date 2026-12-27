// The page that puts new frames into other players.
//   PLAYER_SHOTS=<folder> CJK_FONT=<font> flutter test test/ui/players_test.dart      also pictures of it

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/ports/rife.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

final _shots = Platform.environment['PLAYER_SHOTS'];
const _folder = r'D:\Video\mpv-lazy';

/// Players as `rife player.*` tells of them.
class _Computer {
  List<Map<String, Object>> items = [player()];
  final List<(String, Map<String, Object>)> done = [];

  /// Whether settings outside of the folder change too.
  bool settings = false;

  /// The code with which an action fails.
  final Map<String, String> failing = {};

  static Map<String, Object> player([Map<String, Object> more = const {}]) => {
    'id': _folder,
    'name': 'mpv-lazy',
    'kind': 'mpv_lazy',
    'state': 'ready',
    'running': false,
    'others': <String>[],
    ...more,
  };

  static Map<String, Object> _change(String file, String change, [Map<String, Object> more = const {}]) => {
    'file': '$_folder\\$file',
    'change': change,
    ...more,
  };

  Object answer(String action, Map<String, Object> arguments, {required bool dryRun}) {
    if (action == 'player.list') {
      return {
        'items': arguments.containsKey('folder')
            ? [
                if (arguments['folder'] == r'E:\mpv')
                  player({'id': r'E:\mpv', 'name': 'mpv', 'state': 'needs', 'reason': 'vapoursynth'}),
              ]
            : items,
      };
    }
    if (!dryRun) {
      done.add((action, arguments));
      if (failing[action] case final code?) throw RifeException(code, 'Script evaluation failed: no plugin');
    }
    final restores = action == 'player.restore';
    if (!dryRun && action != 'player.check') {
      final setup = {
        'model': '${arguments['model']}',
        'level': '${arguments['level']}',
        'start': '${arguments['start']}',
        'key': 'TAB',
        'status_key': 'Shift+TAB',
      };
      items = [
        for (final item in items)
          if (item['id'] != arguments['player'])
            item
          else if (restores)
            player()
          else
            {...item, 'state': 'set_up', 'version': '0.2.0', 'setup': setup},
      ];
    }
    const lines = [
      '# >>> RIFE Kit: RIFE Kit puts these lines here and takes them away again',
      'TAB         script-binding rife/switch                  #! VF 滤镜 > RIFE 补帧 开/关',
      'Shift+TAB   script-binding rife/status                  #! VF 滤镜 > RIFE 补帧 状态',
      '#           script-message-to rife level smooth         #! VF 滤镜 > RIFE 补帧 流畅',
      '#           script-message-to rife level balanced       #! VF 滤镜 > RIFE 补帧 平衡',
      '#           script-message-to rife level quality        #! VF 滤镜 > RIFE 补帧 画质',
      '# <<< RIFE Kit',
    ];
    return switch (action) {
      'player.check' => {'new_frames': 11, 'mean_ms': 3.2},
      _ => {
        'changes': [
          for (final file in [
            r'vs-plugins\rifecpp.dll',
            r'vs-plugins\models\rife-4.25.lite-exits.gguf',
            r'portable_config\vs\MEMC_RIFE_VK.vpy',
            r'portable_config\scripts\rife.lua',
            r'portable_config\script-opts\rife.conf',
          ])
            _change(file, restores ? 'remove' : 'add', {if (restores && file.endsWith('.vpy')) 'changed_since': true}),
          _change(r'portable_config\input_uosc.conf', 'edit', {restores ? 'removed' : 'added': lines}),
          if (settings)
            {
              'file': r'HKEY_CURRENT_USER\Software\DAUM\PotPlayerMini64\Settings',
              'change': 'settings',
              'added': ['VapoursynthUse = 1'],
            },
        ],
      },
    };
  }
}

void main() {
  late MemoryRife rife;
  late _Computer computer;
  late PinnedFiles files;
  final app = GlobalKey();
  setUpAll(() async {
    await loadRoboto();
    if (_shots == null) return;
    for (final (name, file) in [
      (
        'MaterialIcons',
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ),
      if (Platform.environment['CJK_FONT'] case final font?) ...[('Microsoft YaHei UI', font), ('Consolas', font)],
    ]) {
      final bytes = ByteData.sublistView(File(file).readAsBytesSync());
      await (FontLoader(name)..addFont(Future.value(bytes))).load();
    }
  });
  setUp(() {
    computer = _Computer();
    rife = MemoryRife()..players = computer.answer;
    files = PinnedFiles();
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    String language = 'en',
    Brightness brightness = Brightness.light,
    bool possible = true,
    VoidCallback? onExtension,
    bool page = true,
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
          key: UniqueKey(),
          rife: rife,
          files: files,
          player: MemoryPlayer(),
          window: MemoryWindow(),
          preferences: await Preferences.load(MemoryStore({'open_with': 'tools', 'level': 'quality'})),
          setsUpPlayers: possible,
          onExtension: onExtension,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (!page) return;
    await tester.tap(find.byIcon(Icons.extension_outlined));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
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

  testWidgets('shows what changes, sets up after the button, and checks', (tester) async {
    await open(tester);
    await tap(tester, 'Set up');
    expect(find.text('Quality').evaluate(), isNotEmpty);
    expect(find.text(r'portable_config\input_uosc.conf'), findsNothing);
    await tap(tester, '5 new files, 1 file changed, can be restored');
    expect(find.text(r'portable_config\input_uosc.conf'), findsOneWidget);
    expect(find.textContaining('+ TAB '), findsOneWidget);
    expect(computer.done, isEmpty);
    await tap(tester, 'Cancel');
    expect(computer.done, isEmpty);

    await tap(tester, 'Set up');
    await tap(tester, 'Balanced');
    await tap(tester, 'After pressing the key');
    await tap(tester, 'Set up');
    expect([for (final (action, _) in computer.done) action], ['player.setup', 'player.check']);
    expect(computer.done.first.$2, {
      'player': _folder,
      'model': '4.25.lite-exits',
      'level': 'balanced',
      'start': 'key',
    });
    expect(find.text('It works: the test clip had 11 new frames'), findsOneWidget);
    expect(find.textContaining('TAB turns new frames on and off'), findsOneWidget);
  });

  testWidgets('a preset is what was measured here', (tester) async {
    await open(tester);
    await tap(tester, 'This device');
    await tester.pump(const Duration(seconds: 3));
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    await tap(tester, 'Tools');
    await tester.tap(find.byIcon(Icons.extension_outlined));
    await tester.pumpAndSettle();
    await tap(tester, 'Set up');
    await tap(tester, 'Set up');
    final sizes = jsonDecode(computer.done.first.$2['known']! as String) as List;
    expect([for (final size in sizes) (size as Map)['lines']], [1080, 1440, 2160]);
  });

  testWidgets('says why no new frames came, and what else failed', (tester) async {
    computer.failing['player.check'] = 'no_new_frames';
    await open(tester);
    await tap(tester, 'Set up');
    await tap(tester, 'Set up');
    expect(find.text('It is set up, but no new frames came in the test clip.'), findsOneWidget);
    expect(find.text('Script evaluation failed: no plugin'), findsOneWidget);
    computer.failing
      ..clear()
      ..['player.restore'] = 'player_running';
    await tap(tester, 'Restore');
    expect(find.text('Somebody has changed this file since. That will be lost.'), findsOneWidget);
    await tap(tester, 'Restore');
    expect(find.text('The player is open. Close it and try again.'), findsOneWidget);
    computer.failing.clear();
    await tap(tester, 'Restore');
    await tap(tester, 'Restore');
    expect(find.text('Found, can be set up'), findsOneWidget);
  });

  testWidgets('one script at a time, and the user chooses which', (tester) async {
    computer.items = [
      _Computer.player({
        'others': ['MEMC_MVT_LQ.vpy'],
      }),
    ];
    await open(tester);
    expect(find.textContaining('MEMC_MVT_LQ.vpy starts with every video'), findsOneWidget);
    await tap(tester, 'Set up');
    expect(find.textContaining('makes way'), findsOneWidget);
    await tap(tester, 'After pressing the key');
    expect(find.textContaining('starts as before'), findsOneWidget);
  });

  testWidgets('PotPlayer has a menu instead of keys, and settings of its own', (tester) async {
    computer
      ..items = [
        _Computer.player({
          'name': 'PotPlayer',
          'kind': 'potplayer',
          'others': ['AviSynth'],
        }),
      ]
      ..settings = true;
    await open(tester);
    await tap(tester, 'Set up');
    await tap(tester, 'After turning it on in its menu');
    expect(find.textContaining('AviSynth makes way'), findsOneWidget);
    await tap(tester, '5 new files, 1 file changed, its settings changed, can be restored');
    expect(find.textContaining('+ VapoursynthUse = 1'), findsOneWidget);
    expect(find.textContaining(r'HKEY_CURRENT_USER\Software'), findsOneWidget);
    await tap(tester, 'Set up');
    expect(find.textContaining('"Enable VapourSynth processing"'), findsOneWidget);
    expect(find.textContaining('TAB'), findsNothing);
  });

  testWidgets('a folder that the user shows', (tester) async {
    await open(tester);
    files.folder = r'C:\empty';
    await tap(tester, 'Choose a folder');
    expect(find.textContaining('no player in this folder'), findsOneWidget);
    files.folder = r'E:\mpv';
    await tap(tester, 'Choose a folder');
    expect(find.text(r'E:\mpv'), findsOneWidget);
    expect(find.textContaining('lacks VapourSynth'), findsOneWidget);
    expect(find.text(_folder), findsOneWidget);
  });

  testWidgets('only where it is possible, and the extension once it is in the store', (tester) async {
    await open(tester, possible: false, page: false);
    expect(find.text('Set up players'), findsNothing);
    await open(tester);
    expect(find.text('Browser extension'), findsNothing);
    var opened = 0;
    await open(tester, onExtension: () => opened++);
    await tap(tester, 'Open the store');
    expect(opened, 1);
  });

  for (final brightness in Brightness.values) {
    testWidgets('pictures, ${brightness.name}', (tester) async {
      computer.items = [
        _Computer.player(),
        _Computer.player({
          'id': r'D:\Program\mpv-test',
          'name': 'mpv-lazy',
          'state': 'update',
          'setup': {'model': 'x', 'level': 'balanced', 'start': 'always', 'key': 'TAB', 'status_key': 'Shift+TAB'},
        }),
        _Computer.player({'id': r'D:\Program\mpv', 'name': 'mpv', 'state': 'needs', 'reason': 'vapoursynth'}),
        _Computer.player({'id': r'C:\Program Files\DAUM\PotPlayer', 'name': 'PotPlayer', 'kind': 'potplayer'}),
      ];
      await open(tester, language: 'zh', brightness: brightness, page: false);
      await shot(tester, 'tools_${brightness.name}');
      await tester.tap(find.byIcon(Icons.extension_outlined));
      await tester.pumpAndSettle();
      await shot(tester, 'players_${brightness.name}');
      await tester.tap(find.text('接入').first);
      await tester.pumpAndSettle();
      await shot(tester, 'setup_${brightness.name}');
      await tap(tester, '将新增 5 个文件，修改 1 个文件，可还原');
      await shot(tester, 'setup_open_${brightness.name}');
      await tap(tester, '接入');
      await shot(tester, 'works_${brightness.name}');
      expect(find.textContaining('接入成功'), findsOneWidget);
      await tester.tap(find.text('还原').first);
      await tester.pumpAndSettle();
      await tap(tester, '取消');
      await open(tester, language: 'zh', brightness: brightness, size: const Size(480, 800));
      expect(tester.takeException(), isNull);
    });
  }
}
