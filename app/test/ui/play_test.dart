import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/player/video_view.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';

void main() {
  late PinnedFiles files;
  late MemoryPlayer player;
  late MemoryVideoArea area;
  setUp(() {
    files = PinnedFiles();
    player = MemoryPlayer();
    area = MemoryVideoArea();
  });

  Future<void> open(WidgetTester tester, {String? video}) async {
    tester.view
      ..physicalSize = const Size(960, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PanelApp(rife: MemoryRife(), files: files, player: player, area: area, video: video));
    await tester.pumpAndSettle();
  }

  testWidgets('a chosen file plays, and the picture is where the page has room', (tester) async {
    await open(tester);
    expect(player.starts, 0);
    files.next = ['/v/a.mkv'];
    await tester.tap(find.text('Choose file'));
    await tester.pumpAndSettle();
    expect(player.opened.single.address, '/v/a.mkv');
    expect(area.shownAt, tester.getRect(find.byType(VideoView)));

    await tester.tap(find.text('Cut'));
    await tester.pumpAndSettle();
    expect(area.shownAt, isNull);
  });

  testWidgets('full screen leaves nothing but the picture', (tester) async {
    await open(tester, video: '/v/a.mkv');
    player.status!.add(const PlayerStatus(address: '/v/a.mkv', fullScreen: true));
    await tester.pumpAndSettle();
    expect(area.fullScreen, isTrue);
    expect(area.shownAt, Offset.zero & const Size(960, 720));
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('mouse and keys go to the player', (tester) async {
    await open(tester, video: '/v/a.mkv');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.keys.first.logicalKey, LogicalKeyboardKey.space);
    await tester.tapAt(tester.getCenter(find.byType(VideoView)));
    expect(player.pointers.whereType<PointerDownEvent>(), hasLength(1));
  });

  testWidgets('after a crash the video goes on where it was', (tester) async {
    await open(tester, video: '/v/a.mkv');
    player.status!.add(const PlayerStatus(address: '/v/a.mkv', position: Duration(seconds: 90), fullScreen: true));
    player.crash();
    await tester.pumpAndSettle();
    expect(area.shownAt, isNull);
    expect(area.fullScreen, isFalse);
    await tester.tap(find.text('resume'));
    await tester.pumpAndSettle();
    expect(player.starts, 2);
    expect(player.opened.last, (address: '/v/a.mkv', start: const Duration(seconds: 90)));
  });
}
