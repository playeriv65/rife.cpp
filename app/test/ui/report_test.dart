// "Send report": where it is offered, what goes along, and that nothing goes without the click.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/state/log.dart';
import 'package:rife_panel/src/state/logged_rife.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/ui/report.dart';

import '../support/memory_log.dart';
import '../support/memory_player.dart';
import '../support/memory_reports.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';

const _film = r'C:\Users\Wang Wei\影片\活着 (1994).mkv';

void main() {
  late MemoryRife rife;
  late MemoryPlayer player;
  late MemoryLog lines;
  late MemoryReports reports;
  late PinnedFiles files;
  late StreamController<AskedReport> asked;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    player = MemoryPlayer();
    lines = MemoryLog();
    reports = MemoryReports();
    files = PinnedFiles();
    asked = StreamController();
  });

  Future<void> open(
    WidgetTester tester, {
    String? videos,
    bool address = true,
    String? video,
    bool start = true,
  }) async {
    tester.view
      ..physicalSize = const Size(1200, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final log = Log(lines);
    if (start) log.start('test');
    await tester.pumpWidget(
      PanelApp(
        log: log,
        reports: address ? reports : null,
        platform: 'windows',
        system: 'windows 11',
        reportAsked: asked.stream,
        videosOfPages: videos == null ? null : () async => videos,
        rife: LoggedRife(rife, log),
        files: files,
        player: player,
        window: MemoryWindow(),
        preferences: await Preferences.load(
          MemoryStore({
            'recent': [
              {'address': _film, 'title': 'To Live', 'position': 1, 'duration': 2},
            ],
            'smooth': true,
            'secret': 'x',
          }),
        ),
        video: video,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Object what) async {
    await tester.tap(what is IconData ? find.byIcon(what) : find.text(what as String));
    await tester.pumpAndSettle();
  }

  testWidgets('from the page about the device to the issue', (tester) async {
    lines.add('2026-12-25 10:00:00.000Z mpv: playing To Live from $_film\n2026-12-25 10:00:00.000Z kit: ended\n');
    await open(tester);
    await tap(tester, Icons.memory);
    await tap(tester, 'Send report');
    await tester.enterText(find.byType(TextField), 'green picture');
    await tester.tap(find.text('GPU').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('uuid'), findsNothing);
    expect(find.textContaining('"driver"'), findsWidgets);
    await tap(tester, Icons.arrow_back);
    expect(find.text('green picture'), findsOneWidget);
    expect(reports.sent, isEmpty);

    await tap(tester, 'Send');
    final report = reports.sent.single;
    expect(report['said'], 'green picture');
    expect(report['about'], 'device');
    expect(report['platform'], 'windows');
    expect(report['settings'], {'smooth': true});
    expect(report['devices'], isNotEmpty);
    final text = jsonEncode(report);
    for (final piece in ['活着', 'Wang', '影片', 'To Live', 'uuid', 'secret']) {
      expect(text, isNot(contains(piece)));
    }
    expect(find.text('K7Q2MX'), findsOneWidget);
    await tap(tester, 'Open an issue');
    final issue = files.browsed.single;
    expect(issue.toString(), startsWith('https://github.com/playeriv65/rife.cpp/issues/new?template=bug.yml'));
    expect(issue.queryParameters['report'], 'K7Q2MX');
    expect(issue.queryParameters['device'], contains('windows 11'));
  });

  testWidgets('on a phone', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    await tap(tester, Icons.settings_outlined);
    expect(find.text('Send report').hitTestable(), findsOneWidget, reason: 'nobody scrolls for it');
    await tap(tester, 'Send report');
    await tap(tester, 'Log');
    await tap(tester, Icons.arrow_back);
    await tester.ensureVisible(find.text('Send'));
    await tap(tester, 'Send');
    expect(find.text('K7Q2MX'), findsOneWidget);
  });

  testWidgets('a program without an address has no button', (tester) async {
    await open(tester, address: false);
    for (final page in [Icons.memory, Icons.settings_outlined]) {
      await tap(tester, page);
      expect(find.text('Send report'), findsNothing);
    }
  });

  testWidgets('a report that does not arrive can be sent again', (tester) async {
    await open(tester);
    await tap(tester, Icons.settings_outlined);
    await tap(tester, 'Send report');
    reports.failure = 'no_connection';
    await tap(tester, 'Send');
    expect(find.textContaining('Not sent'), findsOneWidget);
    reports.failure = null;
    await tap(tester, 'Send');
    expect(find.text('K7Q2MX'), findsOneWidget);
  });

  testWidgets('after a crash it asks once', (tester) async {
    Log(lines).start('before');
    await open(tester);
    expect(find.textContaining('did not close'), findsOneWidget);
    expect(reports.sent, isEmpty);
    await tap(tester, Icons.close);
    expect(find.textContaining('did not close'), findsNothing);
  });

  testWidgets('no question after a start that ended', (tester) async {
    Log(lines)
      ..start('before')
      ..end();
    await open(tester);
    expect(find.textContaining('did not close'), findsNothing);
  });

  testWidgets('a player that crashed', (tester) async {
    await open(tester, video: _film);
    player.status!.addError(const PlayerException('ended', 'exit status 1'));
    await tester.pumpAndSettle();
    await tap(tester, 'Send report');
    await tap(tester, 'Send');
    expect(reports.sent.single['about'], 'ended');
    expect(reports.sent.single['log'], contains('player: error ended: exit status 1'));
  });

  testWidgets('from the log over a web page', (tester) async {
    await open(tester);
    var closed = 0;
    asked.add((about: 'log', closed: () => closed++));
    await tester.pumpAndSettle();
    await tap(tester, 'Send');
    expect(find.text('Sent'), findsOneWidget);
    expect(reports.sent.single['about'], 'log');
    expect(closed, 0);
    await tap(tester, 'Close');
    expect(find.text('Sent'), findsNothing);
    expect(closed, 1);
  });

  testWidgets('from the popup of the extension, with the videos of other pages', (tester) async {
    asked.add((about: 'video on a page', closed: () {})); // before there is anything to listen
    await open(
      tester,
      videos: 'site: www.example.com\nvideo: new, film 1920x1080, at https://www.example.com/watch?v=1',
    );
    await tap(tester, 'Videos on web pages');
    expect(find.textContaining('site: www.example.com'), findsOneWidget);
    await tap(tester, Icons.arrow_back);
    await tap(tester, 'Send');
    expect(reports.sent.single['about'], 'video on a page');
    expect(reports.sent.single['videos'], 'site: www.example.com\nvideo: new, film 1920x1080, at <link>');
  });

  testWidgets('the times of the levels go along, and why there are none', (tester) async {
    await open(tester);
    await tap(tester, Icons.memory);
    rife.speedTests.last.fail('device_failed');
    await tester.pumpAndSettle();
    await tap(tester, Icons.settings_outlined);
    await tap(tester, 'Send report');
    await tap(tester, 'Send');
    await tap(tester, 'Close');
    expect(reports.sent.last['benchmark'], containsPair('error', 'device_failed: message of device_failed'));
    await tap(tester, Icons.memory);
    await tap(tester, 'Measure');
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    await tap(tester, 'Send report');
    await tester.tap(find.text('Send').last); // the page behind it has one too
    await tester.pumpAndSettle();
    final benchmark = reports.sent.last['benchmark']! as Map;
    expect(benchmark, isNot(contains('error')));
    expect(((benchmark['sizes'] as List).first as Map)['items'], isNotEmpty);
  });
}
