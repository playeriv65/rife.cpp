// The page that brings the extension into the browsers of the user.
//   BROWSER_SHOTS=<folder> CJK_FONT=<font> flutter test test/ui/browsers_test.dart      also pictures of it

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/model/found_browser.dart';
import 'package:rife_panel/src/ports/browsers.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';

import '../support/memory_browsers.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

final _shots = Platform.environment['BROWSER_SHOTS'];

void main() {
  late MemoryBrowsers browsers;
  late MemoryStore store;
  String? copied;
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
    browsers = MemoryBrowsers();
    store = MemoryStore({'open_with': 'tools'});
    copied = null;
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    String language = 'en',
    Brightness brightness = Brightness.light,
    Map<BrowserKind, String> stores = const {},
    bool possible = true,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher
      ..localesTestValue = [Locale(language)]
      ..platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(
      RepaintBoundary(
        key: app,
        child: PanelApp(
          key: UniqueKey(),
          rife: MemoryRife(),
          files: PinnedFiles(),
          player: MemoryPlayer(),
          window: MemoryWindow(),
          preferences: await Preferences.load(store),
          setsUpPlayers: possible,
          browsers: possible ? browsers : null,
          stores: stores,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text, {int at = 0}) async {
    await tester.ensureVisible(find.text(text).at(at));
    await tester.tap(find.text(text).at(at));
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (_shots == null) return;
    await tester.runAsync(() async {
      for (final image in find.byType(Image).evaluate()) {
        await precacheImage((image.widget as Image).image, image);
      }
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final image = await (app.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(p.join(_shots!, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('one button, the steps, and the answer of the browser', (tester) async {
    await open(tester);
    await tap(tester, 'Browser extension');
    expect(find.text('Found, can be installed'), findsNWidgets(2));
    await tap(tester, 'Install', at: 1);
    expect(browsers.state, Placed.current);
    expect(browsers.opened, [(BrowserKind.edge, null)]);
    expect(copied, 'edge://extensions');
    expect(find.text('Waiting for Microsoft Edge'), findsOneWidget);
    await tap(tester, 'Copy the folder');
    expect(copied, browsers.folder);
    await tap(tester, 'Copy the address');
    expect(copied, 'edge://extensions');

    browsers.heard!(BrowserKind.edge);
    await tester.pumpAndSettle();
    expect(find.textContaining('Installed.'), findsOneWidget);
    expect(find.text('Copy the folder'), findsNothing);
    expect(browsers.heard, isNull);

    // It is known at the next start, as long as the files are there
    await open(tester);
    await tap(tester, 'Browser extension');
    expect(find.text('Install again'), findsOneWidget);
    browsers.state = Placed.nowhere;
    await open(tester);
    await tap(tester, 'Browser extension');
    expect(find.text('Install again'), findsNothing);
  });

  testWidgets('one browser at a time, and it can be left', (tester) async {
    await open(tester);
    await tap(tester, 'Browser extension');
    await tap(tester, 'Install');
    expect(find.text('Waiting for Chrome'), findsOneWidget);
    await tap(tester, 'Install');
    expect(find.text('Waiting for Chrome'), findsNothing);
    expect(find.text('Waiting for Microsoft Edge'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(find.text('Install'), findsNWidgets(2));
    expect(browsers.heard, isNull);
  });

  testWidgets('a newer extension, only for whom has one', (tester) async {
    browsers.state = Placed.old;
    await open(tester);
    await tap(tester, 'Browser extension');
    expect(find.text('Update'), findsNothing);
    store.values = {
      ...store.values,
      'extension_in': ['chrome'],
    };
    await open(tester);
    await tap(tester, 'Browser extension');
    await tap(tester, 'Update');
    expect(browsers.state, Placed.current);
    expect(find.textContaining('Restart the browser'), findsOneWidget);
  });

  testWidgets('says that it cannot write', (tester) async {
    browsers.failure = const FileSystemException('full');
    await open(tester);
    await tap(tester, 'Browser extension');
    await tap(tester, 'Install');
    expect(find.text('The folder cannot be written to.'), findsOneWidget);
    expect(browsers.opened, isEmpty);
  });

  testWidgets('from the store, once it is there', (tester) async {
    await open(tester, stores: {BrowserKind.edge: 'https://store.example/rife-kit'});
    await tap(tester, 'Browser extension');
    expect(find.text('Install'), findsOneWidget);
    await tap(tester, 'Open the store');
    expect(browsers.opened, [(BrowserKind.edge, 'https://store.example/rife-kit')]);
    expect(browsers.state, Placed.nowhere);
  });

  testWidgets('without browsers, and where it is not possible', (tester) async {
    browsers.all = const [];
    await open(tester);
    await tap(tester, 'Browser extension');
    expect(find.textContaining('Neither Chrome'), findsOneWidget);
    await open(tester, possible: false);
    expect(find.text('Browser extension'), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('pictures, ${brightness.name}', (tester) async {
      await open(tester, language: 'zh', brightness: brightness);
      await shot(tester, 'tools_${brightness.name}');
      await tap(tester, '浏览器扩展');
      await shot(tester, 'browsers_${brightness.name}');
      await tap(tester, '安装');
      await shot(tester, 'chrome_${brightness.name}');
      browsers.heard!(BrowserKind.chrome);
      await tester.pumpAndSettle();
      await tap(tester, '安装');
      await shot(tester, 'edge_${brightness.name}');
      browsers.heard!(BrowserKind.edge);
      await tester.pumpAndSettle();
      await shot(tester, 'installed_${brightness.name}');
      expect(tester.takeException(), isNull);
    });
  }
}
