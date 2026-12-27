import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/level_table.dart';
import 'package:rife_panel/src/ui/preparation.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

/// The interface as the home page of the browser extension, whose choice counts for the videos of other pages.
void main() {
  late MemoryRife rife;
  late MemoryStore store;
  late int downloads;
  late List<bool> everywhere;
  late StreamController<Json> others;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    store = MemoryStore();
    others = StreamController.broadcast(sync: true);
    downloads = 0;
    everywhere = [];
  });

  Future<void> open(WidgetTester tester, {Size size = const Size(1280, 800), String language = 'en'}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = [Locale(language)];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(
        key: UniqueKey(),
        rife: rife,
        files: PinnedFiles(),
        player: MemoryPlayer(),
        window: MemoryWindow()..pictureBelow = true,
        preferences: await Preferences.load(store, changes: others.stream),
        browser: true,
        extension: true,
        onDownloads: () => ++downloads,
        onEverywhere: everywhere.add,
      ),
    );
    await tester.pumpAndSettle();
  }

  final panel = find.byType(Preparation);
  Finder inPanel(Finder finder) => find.descendant(of: panel, matching: finder);
  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(inPanel(find.text(text)));
    await tester.tap(inPanel(find.text(text)));
    await tester.pumpAndSettle();
  }

  Finder chosen(String text) => find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.checked == true && widget.properties.label == text,
  );

  testWidgets('begins with the choice, above the table, and prepares itself', (tester) async {
    await open(tester);
    expect(rife.speedTests, hasLength(1));
    expect(find.text('Videos on web pages'), findsOneWidget);
    expect(tester.getRect(panel).bottom, lessThan(tester.getRect(find.byType(LevelTable)).top));
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(inPanel(find.byIcon(Icons.check_circle)), findsNWidgets(3));
  });

  testWidgets('a preset is kept for the pages, balanced is the first one', (tester) async {
    await open(tester);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(chosen('Balanced'), findsOneWidget);
    await tap(tester, 'Smooth');
    expect(store.values['level'], 'smooth');
    expect(chosen('Smooth'), findsOneWidget);
    expect(chosen('Balanced'), findsNothing);
  });

  testWidgets('follows what is chosen over a video, and keeps it', (tester) async {
    await open(tester);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    others.add({...store.values, 'level': 'quality'});
    await tester.pumpAndSettle();
    expect(chosen('Quality'), findsOneWidget);
    expect(chosen('Balanced'), findsNothing);
    others.add({...store.values, 'level': 'all/4', 'language': 'zh'});
    await tester.pumpAndSettle();
    expect(chosen('画质'), findsNothing);
    expect(find.text('网页视频'), findsOneWidget);
  });

  testWidgets('the settings list the sites, and each can be removed', (tester) async {
    store = MemoryStore({
      'sites': {
        'a.example': ['https://a.example/*'],
        'b.example': ['https://b.example/*', 'https://player.example/*'],
      },
    });
    await open(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('b.example'), findsOneWidget);
    await tester.tap(find.text('Remove').first);
    await tester.pumpAndSettle();
    expect(find.text('a.example'), findsNothing);
    expect(store.values['sites'], {
      'b.example': ['https://b.example/*', 'https://player.example/*'],
    });
  });

  testWidgets('the ball can be switched off, and on for all pages, for which the browser is asked first', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    bool on(String text) => tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, text)).value;
    const all = 'Show the ball on all pages with a video';
    expect(on('Show the ball where the extension is used'), isTrue);
    expect(on(all), isFalse);
    await tester.tap(find.text(all));
    await tester.pumpAndSettle();
    expect(everywhere, [true]);
    expect(on(all), isFalse); // nobody has answered yet
    others.add({...store.values, 'everywhere': true});
    await tester.pumpAndSettle();
    expect(on(all), isTrue);
    await tester.tap(find.text('Show the ball where the extension is used'));
    await tester.pumpAndSettle();
    expect(store.values['ball'], isFalse);
    expect(on(all), isFalse);
  });

  testWidgets('every level can be named, and stays named', (tester) async {
    await open(tester);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    expect(inPanel(find.byType(ChoiceChip)), findsNothing);
    await tap(tester, 'By hand');
    await tap(tester, 'All lines, 5 blocks');
    expect(store.values['level'], 'all/4');
    await open(tester);
    final chips = tester.widgetList<ChoiceChip>(inPanel(find.byType(ChoiceChip)));
    expect(
      [
        for (final chip in chips)
          if (chip.selected) (chip.label as Text).data,
      ],
      ['All lines, 5 blocks'],
    );
  });

  testWidgets('an entry leads to the version for computers', (tester) async {
    await open(tester);
    await tester.tap(find.text('Desktop'));
    expect(downloads, 1);
  });

  for (final size in const [Size(1280, 800), Size(700, 600), Size(360, 740)]) {
    for (final language in ['en', 'zh']) {
      testWidgets('it fits at $size in $language', (tester) async {
        await open(tester, size: size, language: language);
        rife.speedTests.last.finishTest(slowdown: 9);
        await tester.pumpAndSettle();
        await tap(tester, language == 'en' ? 'By hand' : '手动');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
