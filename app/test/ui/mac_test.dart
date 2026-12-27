import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/player/key_names.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

void main() {
  setUpAll(loadRoboto);

  /// The name of [key] while [held] are down.
  Future<String?> name(WidgetTester tester, LogicalKeyboardKey key, List<LogicalKeyboardKey> held) async {
    String? name;
    final focus = FocusNode();
    await tester.pumpWidget(
      Focus(
        focusNode: focus,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && event.logicalKey == key) name = keyName(event);
          return KeyEventResult.handled;
        },
        child: const SizedBox(),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    for (final other in held) {
      await tester.sendKeyDownEvent(other);
    }
    await tester.sendKeyEvent(key);
    for (final other in held.reversed) {
      await tester.sendKeyUpEvent(other);
    }
    focus.dispose();
    return name;
  }

  const cmd = LogicalKeyboardKey.metaLeft, shift = LogicalKeyboardKey.shiftLeft, ctrl = LogicalKeyboardKey.controlLeft;
  for (final (key, held, expected) in [
    (LogicalKeyboardKey.keyO, [cmd], 'Ctrl+o'),
    (LogicalKeyboardKey.keyO, [cmd, shift], 'Ctrl+Shift+o'),
    (LogicalKeyboardKey.arrowLeft, <LogicalKeyboardKey>[], 'LEFT'),
    // These belong to the menus and the system
    (LogicalKeyboardKey.keyQ, [cmd], null),
    (LogicalKeyboardKey.comma, [cmd], null),
    (LogicalKeyboardKey.keyF, [ctrl, cmd], null),
  ]) {
    testWidgets(
      'on a Mac ${[...held, key].map((k) => k.keyLabel).join(' ')} is $expected',
      (tester) async => expect(await name(tester, key, held), expected),
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets('keys are written as on a Mac', (tester) async {
    expect(['Ctrl+o', 'Ctrl+Shift+o', 'Shift+LEFT', 'L', 'BS', 'Ctrl++'].map(keyText), [
      '⌘O',
      '⇧⌘O',
      '⇧←',
      'L',
      '⌫',
      '⌘+',
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the menus of a Mac lead to every page', (tester) async {
    late List<Object?> menus;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.menu, (call) async {
      if (call.method == 'Menu.setMenus') menus = (call.arguments as Map)['0'] as List<Object?>;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.menu, null));
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      PanelApp(
        rife: MemoryRife(),
        files: PinnedFiles(),
        player: MemoryPlayer(),
        window: MemoryWindow(),
        preferences: await Preferences.load(MemoryStore()),
        menuBar: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      [for (final menu in menus.cast<Map<Object?, Object?>>()) menu['label']],
      ['RIFE Kit', 'File', 'View', 'Window'],
    );

    Map<Object?, Object?> item(List<Object?> items, String label) => items
        .cast<Map<Object?, Object?>>()
        .expand((item) => [item, ...?(item['children'] as List?)?.cast<Map<Object?, Object?>>()])
        .firstWhere((item) => item['label'] == label);
    Future<void> choose(String label) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.menu.name,
        SystemChannels.menu.codec.encodeMethodCall(MethodCall('Menu.selectedCallback', item(menus, label)['id'])),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await choose('Settings…');
    expect(find.text('Models'), findsOneWidget);
    await choose('Tools');
    expect(find.text('Slow motion'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
