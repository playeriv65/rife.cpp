// "Send report": where it is offered, when a dialog asks by itself, what goes along, and that nothing goes without the click.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/player_status.dart';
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
  late StreamController<String> handed;
  late MemoryStore store;
  setUpAll(loadRoboto);
  setUp(() {
    rife = MemoryRife();
    player = MemoryPlayer();
    lines = MemoryLog();
    reports = MemoryReports();
    files = PinnedFiles();
    asked = StreamController();
    handed = StreamController.broadcast();
    store = MemoryStore({
      'recent': [
        {'address': _film, 'title': 'To Live', 'position': 1, 'duration': 2},
      ],
      'smooth': true,
      'secret': 'x',
    });
  });

  Future<void> open(
    WidgetTester tester, {
    String? videos,
    bool address = true,
    String? video,
    Size size = const Size(1200, 900),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final log = Log(lines)..start('test');
    if (asked.hasListener) asked = StreamController();
    await tester.pumpWidget(
      PanelApp(
        key: UniqueKey(), // a new start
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
        preferences: await Preferences.load(store),
        handed: handed.stream,
        video: video,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Object what) async {
    final found = what is IconData ? find.byIcon(what) : find.text(what as String);
    final above = find.descendant(of: find.byType(Dialog), matching: found);
    await tester.tap(above.evaluate().isEmpty ? found : above);
    await tester.pumpAndSettle();
  }

  const plays = PlayerStatus(address: _film, width: 1920, height: 1080, position: Duration(seconds: 1));
  Future<void> report(WidgetTester tester, PlayerStatus status) async {
    player.status!.add(status);
    await tester.pumpAndSettle();
  }

  /// The person closes the film.
  Future<void> closeFilm(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await report(tester, const PlayerStatus());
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

  group('after a start that did not come to its end', () {
    const crashed = 'RIFE Kit did not close properly last time.';
    setUp(() => Log(lines).start('before'));

    testWidgets('a dialog asks once', (tester) async {
      await open(tester);
      expect(find.widgetWithText(Dialog, crashed), findsOneWidget);
      await tap(tester, 'No thanks');
      expect(find.text(crashed), findsNothing);
      expect(reports.sent, isEmpty);
    });

    testWidgets('and leads to the report', (tester) async {
      await open(tester);
      await tap(tester, 'Send report');
      expect(find.text(crashed), findsNothing);
      expect(reports.sent, isEmpty);
      await tap(tester, 'Send');
      expect(reports.sent.single['about'], 'crash');
    });

    testWidgets('what was asked for comes first, and one after the other', (tester) async {
      asked.add((about: 'log', closed: () {}));
      await open(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text(crashed), findsNothing);
      await tap(tester, 'Cancel');
      expect(find.widgetWithText(Dialog, crashed), findsOneWidget);
    });

    testWidgets('a film comes first, also when it is paused or at its end', (tester) async {
      await open(tester, video: _film);
      expect(find.byType(Dialog), findsNothing);
      for (final status in [
        plays,
        const PlayerStatus(address: _film, width: 1920, height: 1080, position: Duration(seconds: 1), paused: true),
        const PlayerStatus(address: _film, width: 1920, height: 1080, ended: true),
      ]) {
        await report(tester, status);
        expect(find.byType(Dialog), findsNothing);
      }
      await closeFilm(tester);
      expect(find.widgetWithText(Dialog, crashed), findsOneWidget);
      expect(reports.sent, isEmpty);
    });

    testWidgets('a film that is opened from outside takes the place of the question, which comes back', (tester) async {
      await open(tester);
      expect(find.widgetWithText(Dialog, crashed), findsOneWidget);
      handed.add(_film);
      await tester.pumpAndSettle();
      await report(tester, plays);
      expect(find.byType(Dialog), findsNothing);
      await closeFilm(tester);
      expect(find.widgetWithText(Dialog, crashed), findsOneWidget);
      await tap(tester, 'No thanks');
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('a film that is open until the program ends leaves the question to the next start', (tester) async {
      await open(tester, video: _film);
      await report(tester, plays);
      Log(lines).end();
      await open(tester);
      expect(find.widgetWithText(Dialog, crashed), findsOneWidget);
      await tap(tester, 'No thanks');
      Log(lines).end();
      await open(tester);
      expect(find.byType(Dialog), findsNothing, reason: 'asked once');
    });
  });

  testWidgets('no question after a start that ended', (tester) async {
    Log(lines)
      ..start('before')
      ..end();
    await open(tester);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('a player that crashed', (tester) async {
    await open(tester, video: _film);
    player.status!.addError(const PlayerException('ended', 'exit status 1'));
    await tester.pumpAndSettle();
    await tap(tester, 'Send report');
    await tap(tester, 'Send');
    expect(reports.sent.single['about'], 'ended');
    expect(reports.sent.single['log'], contains('player: error ended: exit status 1'));
    await tap(tester, 'Close');
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Send report'), findsOneWidget, reason: 'the way back to it');
  });

  testWidgets('a speed test that failed, once per start, on a small phone by keyboard', (tester) async {
    await open(tester, size: const Size(320, 568));
    rife.speedTests.last.fail('device_failed');
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    expect(find.descendant(of: dialog, matching: find.textContaining('GPU')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    await tap(tester, 'Measure');
    rife.speedTests.last.fail('device_failed');
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    await tap(tester, 'Measure');
    rife.speedTests.last.fail('wrong_picture');
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
  });

  group('new frames that fail', () {
    const paused = PlayerStatus(
      address: _film,
      width: 1920,
      height: 1080,
      position: Duration(seconds: 1),
      paused: true,
    );
    Future<void> fail(WidgetTester tester) async {
      await open(tester, video: _film);
      await report(tester, plays);
      player.status!.addError(const PlayerException('not_smooth', 'no filter'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await report(tester, paused);
      expect(find.byType(Dialog), findsNothing);
    }

    testWidgets('are asked about when the film is closed, and the space key is that of the film', (tester) async {
      await fail(tester);
      player.commands.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(player.commands, isNotEmpty);
      await closeFilm(tester);
      expect(find.byType(Dialog), findsOneWidget);
      await tap(tester, 'Close');
      expect(find.byType(Dialog), findsNothing);
      expect(reports.sent, isEmpty);
    });

    testWidgets('are asked about at the next start, before a film', (tester) async {
      await fail(tester);
      Log(lines).end();
      await open(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(reports.sent, isEmpty);
      await tap(tester, 'Send report');
      await tap(tester, 'Send');
      expect(reports.sent.single['about'], 'not_smooth');
      await tap(tester, 'Close');
      Log(lines).end();
      await open(tester);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('or behind the film with which that start begins', (tester) async {
      await fail(tester);
      Log(lines).end();
      await open(tester, video: _film);
      await report(tester, plays);
      expect(find.byType(Dialog), findsNothing);
      await closeFilm(tester);
      expect(find.byType(Dialog), findsOneWidget);
      await tap(tester, 'Close');
      expect(find.byType(Dialog), findsNothing);
    });
  });

  testWidgets('conversions: nothing for what a person can mend, one dialog after the other for the rest', (
    tester,
  ) async {
    await open(tester);
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tap(tester, 'Tools');
    await tap(tester, 'Frame interpolation');
    files.next = ['/v/a.mp4', '/v/b.mp4', '/v/c.mp4', '/v/d.mp4'];
    await tester.tap(find.text('Choose files'));
    // The bar of the job that runs never settles
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await settle();
    for (final code in ['disk_full', 'device_failed', 'device_failed', 'no_encoder']) {
      rife.runs.last.fail(code);
      await settle();
      expect(find.byType(Dialog), code == 'disk_full' ? findsNothing : findsOneWidget);
    }
    await tap(tester, 'Close');
    expect(find.byType(Dialog), findsOneWidget);
    await tap(tester, 'Close');
    expect(find.byType(Dialog), findsNothing);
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
    await tap(tester, 'Close');
    await tap(tester, Icons.settings_outlined);
    await tap(tester, 'Send report');
    await tap(tester, 'Send');
    await tap(tester, 'Close');
    expect(reports.sent.last['benchmark'], containsPair('error', 'device_failed: message of device_failed'));
    await tap(tester, Icons.memory);
    await tap(tester, 'Measure');
    rife.speedTests.last.finishTest();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tap(tester, 'Send report');
    await tap(tester, 'Send');
    final benchmark = reports.sent.last['benchmark']! as Map;
    expect(benchmark, isNot(contains('error')));
    expect(((benchmark['sizes'] as List).first as Map)['items'], isNotEmpty);
  });
}
