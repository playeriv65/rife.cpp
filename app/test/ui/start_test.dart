import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/device_page.dart';
import 'package:rife_panel/src/ui/player/play_page.dart';
import 'package:rife_panel/src/ui/tools_page.dart';

import '../support/memory_handheld.dart';
import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

/// With which page the program opens.
void main() {
  late MemoryStore store;
  late MemoryPlayer player;
  setUpAll(loadRoboto);
  setUp(() {
    store = MemoryStore();
    player = MemoryPlayer();
  });

  Future<void> open(WidgetTester tester, {String? video, bool browser = false, MemoryHandheld? phone}) async {
    tester.view
      ..physicalSize = phone == null ? const Size(1280, 800) : const Size(400, 860)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      PanelApp(
        key: UniqueKey(),
        rife: MemoryRife(),
        files: PinnedFiles(),
        player: player,
        window: MemoryWindow(),
        preferences: await Preferences.load(store),
        video: video,
        browser: browser,
        onDownloads: browser ? () {} : null,
        handheld: phone,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the first start, and one with settings from before there was a choice, show this device', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(DevicePage), findsOneWidget);
    store = MemoryStore({
      'language': 'en',
      'level': 'quality',
      'recent': [
        {'address': '/v/a.mkv', 'title': 'a.mkv', 'position': 1, 'duration': 9},
      ],
    });
    await open(tester);
    expect(find.byType(DevicePage), findsOneWidget);
    await open(tester, browser: true);
    expect(find.byType(DevicePage), findsOneWidget);
  });

  testWidgets('what is chosen in the settings is kept', (tester) async {
    await open(tester);
    for (final (name, page) in [('Tools', ToolsPage), ('Player', PlayPage), ('This device', DevicePage)]) {
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Open with'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, name));
      await tester.pumpAndSettle();
      await open(tester);
      expect(find.byType(page), findsOneWidget);
    }
  });

  testWidgets('a film from outside goes to the player, whatever was chosen', (tester) async {
    for (final chosen in [null, 'tools']) {
      store = MemoryStore({'open_with': ?chosen});
      await open(tester, video: '/v/a.mkv');
      expect(find.byType(PlayPage), findsOneWidget);
      expect(player.opened.last.address, '/v/a.mkv');
    }
  });

  testWidgets('a phone has the same order below', (tester) async {
    final phone = MemoryHandheld();
    addTearDown(phone.close);
    await open(tester, phone: phone);
    expect(find.byType(DevicePage), findsOneWidget);
    expect(
      [for (final entry in tester.widgetList<NavigationDestination>(find.byType(NavigationDestination))) entry.label],
      ['This device', 'Player', 'Tools', 'Settings'],
    );
    phone.films.add('content://films/1');
    await tester.pumpAndSettle();
    expect(find.byType(PlayPage), findsOneWidget);
  });
}
