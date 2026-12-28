// Every page with the letters of the system at double size, in narrow and wide windows and all languages: nothing is wider or higher than its place.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/state/log.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/app.dart';
import 'package:rife_panel/src/state/controls.dart';
import 'package:rife_panel/src/ui/report.dart';
import 'package:rife_panel/src/ui/tools_page.dart';

import '../support/memory_comparisons.dart';
import '../support/memory_handheld.dart';
import '../support/memory_log.dart';
import '../support/memory_player.dart';
import '../support/memory_reports.dart';
import '../support/memory_rife.dart';
import '../support/pinned_files.dart';
import '../support/roboto.dart';
import 'phone_test.dart' show controlsOf, film, filmAddress;

enum _Kind { computer, phone, browser, extension }

const _windows = [
  (Size(320, 568), _Kind.phone),
  (Size(412, 915), _Kind.phone),
  (Size(915, 412), _Kind.phone),
  (Size(360, 740), _Kind.phone),
  (Size(600, 960), _Kind.phone),
  (Size(700, 300), _Kind.phone),
  (Size(400, 800), _Kind.browser),
  (Size(400, 800), _Kind.extension),
  (Size(500, 400), _Kind.computer),
  (Size(800, 600), _Kind.computer),
  (Size(1000, 640), _Kind.computer),
  (Size(1280, 720), _Kind.computer),
  (Size(1920, 1080), _Kind.computer),
  (Size(1280, 720), _Kind.browser),
];

/// Players in every state that has texts or buttons of its own.
List<Map<String, Object>> _players() => [
  for (final (i, more) in const [
    {'state': 'ready'},
    {'state': 'update'},
    {'state': 'unfinished'},
    {'state': 'needs', 'reason': 'vapoursynth'},
    {
      'state': 'set_up',
      'version': '0.2.0',
      'setup': {'model': 'm', 'level': 'balanced', 'start': 'always', 'key': 'TAB', 'status_key': 'Shift+TAB'},
    },
  ].indexed)
    {
      'id': 'D:\\Video\\A folder with a long name\\player $i',
      'name': 'MPC Video Player',
      'kind': 'mpv_lazy',
      'running': false,
      'others': <String>['MEMC_RIFE_NV.vpy'],
      ...more,
    },
];

void main() {
  setUpAll(loadRoboto);

  for (final (size, kind) in _windows) {
    for (final locale in L10n.supportedLocales) {
      testWidgets('${kind.name} ${size.width.round()} x ${size.height.round()} in $locale', (tester) async {
        final l10n = lookupL10n(locale);
        final rife = MemoryRife(), files = PinnedFiles(), handheld = MemoryHandheld(), mpv = MemoryPlayer();
        addTearDown(handheld.close);
        rife.players = (action, _, {required dryRun}) => {'items': _players()};
        final asked = StreamController<AskedReport>();
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher
          ..textScaleFactorTestValue = 2
          ..localesTestValue = [locale]
          ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAllTestValues);

        // All of them at once, each with its page
        var page = 'start';
        final wrong = <String>[];
        Future<void> rest() async {
          // Not until all is still: bars without a value turn for ever
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        Future<void> look(String at, [Future<void> Function()? act]) async {
          page = at;
          await act?.call();
          await rest();
          if (tester.takeException() case final error?) wrong.add('$page: ${'$error'.split('\n').first}');
          for (final text in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
            if (!text.hasSize) continue; // of a page below
            if (text.size.width < 1 && text.text.toPlainText().trim().isNotEmpty) {
              wrong.add('$page: no room for "${text.text.toPlainText()}"');
            }
            // Names of files may end in dots, everything else is read to its end, and no word is broken in two
            if (text.overflow == TextOverflow.ellipsis) continue;
            final said = text.text.toPlainText();
            // Nor names that somebody else has given, or the words on the pictures of a comparison, which are cut with them
            final given = said.contains('.mkv') || RegExp(r'\w{20}').hasMatch(said) || said == l10n.fps('24');
            if (given || said.length < 2) continue;
            // Chinese breaks behind every sign
            if (text.softWrap && RegExp('[\u4e00-\u9fff]').hasMatch(said)) continue;
            final needed = text.softWrap
                ? text.getMinIntrinsicWidth(double.infinity)
                : text.getMaxIntrinsicWidth(double.infinity);
            if (needed > text.size.width + 1) wrong.add('$page: too narrow for "${text.text.toPlainText()}"');
          }
          for (final dialog = find.byType(Dialog); dialog.evaluate().isNotEmpty; await rest()) {
            Navigator.of(tester.element(dialog.last)).pop();
          }
        }

        /// Through everything that scrolls, because lists build only what is near; to [end], if it is given.
        Future<void> scroll([Finder? end]) async {
          for (final list in find.byType(Scrollable).evaluate().toList()) {
            if (!list.mounted) continue;
            final position = ((list as StatefulElement).state as ScrollableState).position;
            if (position.axis == Axis.horizontal) continue;
            for (var at = 0.0; at < position.maxScrollExtent + 200; at += 200) {
              position.jumpTo(math.min(at, position.maxScrollExtent));
              await tester.pump();
              if (end?.evaluate().isNotEmpty ?? false) return;
            }
            position.jumpTo(0);
          }
          await tester.pump();
        }

        Future<void> tap(Finder what) async {
          if (what.evaluate().isEmpty) await scroll(what);
          await tester.ensureVisible(what.first);
          await tester.pump();
          if (what.hitTestable().evaluate().isEmpty) {
            return wrong.add('$page: nobody can press ${what.describeMatch(Plurality.one)}');
          }
          await tester.tap(what.first);
        }

        await tester.pumpWidget(
          PanelApp(
            log: Log(MemoryLog())..start('test'),
            reports: MemoryReports(),
            reportAsked: asked.stream,
            rife: rife,
            files: files,
            player: mpv,
            window: MemoryWindow(),
            demo: (address: '/kit/demo.mp4', version: '1'),
            comparisons: MemoryComparisons(),
            preferences: await Preferences.load(
              MemoryStore({
                'recent': [
                  {
                    'address': '/v/a.mkv',
                    'title': 'A film with a long name (2024).mkv',
                    'position': 4200,
                    'duration': 6720,
                  },
                ],
              }),
            ),
            handheld: kind == _Kind.phone ? handheld : null,
            browser: kind == _Kind.browser || kind == _Kind.extension,
            extension: kind == _Kind.extension,
            onDownloads: kind == _Kind.browser || kind == _Kind.extension ? () {} : null,
            setsUpPlayers: kind == _Kind.computer,
            onExtension: kind == _Kind.computer ? () {} : null,
          ),
        );
        await look('device');
        final device = find.byIcon(Icons.memory), player = find.byIcon(Icons.play_circle_outline);
        final tools = find.byIcon(Icons.grid_view), settings = find.byIcon(Icons.settings_outlined);
        await scroll();
        if (kind == _Kind.browser) await look('device, asked', () => tap(find.text(l10n.measure)));
        await look('device, measuring', () async => rife.speedTests.last.times(5));
        await look('player, measuring', () => tap(player));
        await look('device again', () => tap(device));
        if (rife.speedTests.last.aborted) await look('device, asked', () => tap(find.text(l10n.measure)));
        await look('question about the times', () async => rife.speedTests.last.finishTest());
        await look('device, measured');
        await scroll();
        await look('device, slower', () => tap(find.text(l10n.measureAgain)));
        await look('question', () async => rife.speedTests.last.fail('device_failed'));
        await look('device, failed');
        await look('report', () async => asked.add((about: 'device', closed: () {})));

        await look('player, failed', () => tap(player));
        await scroll();
        await look('player, link', () => tap(find.byIcon(Icons.link)));

        await look('settings', () => tap(settings));
        await scroll();
        await look('about', () => tap(find.text(l10n.about)));

        for (final tool in Tool.values) {
          await look('tools', () => tap(tools));
          await scroll();
          final card = find.text(tool.label(l10n));
          if (card.evaluate().isEmpty) continue;
          await look(tool.name, () => tap(card));
          await scroll();
          switch (tool) {
            case Tool.interpolate:
              files.next = ['/v/A film with a long name (2024) 1080p.mkv', '/v/b.mp4', '/v/c.mp4'];
              await look('jobs', () => tap(find.text(l10n.chooseFiles)));
              await look('jobs, one runs', () async {
                rife.runs.last.onNotKept!([
                  'alpha',
                  '4:4:4',
                  '12 bit',
                  'HDR metadata',
                  'HDR10+',
                  'Dolby Vision',
                  'subtitles',
                ]);
                rife.runs.last.onProgress!((fraction: 0.4, remaining: const Duration(hours: 1, minutes: 2)));
              });
              await look(
                'jobs, one is done',
                () async => rife.runs.last.finish('/v/A film with a long name (2024) 1080p_60fps.mkv'),
              );
              await look('jobs, one failed', () async => rife.runs.last.fail('no_encoder'));
              await look('jobs, one is there', () async => rife.runs.last.fail('output_exists'));
              await scroll();
            case Tool.compare:
              files.next = ['/v/A film with a long name (2024) 1080p.mkv'];
              await look('compare, one', () => tap(find.text(l10n.chooseFile)));
              await look('compare, two', () => tap(find.text(l10n.chooseFile).last));
            case Tool.players:
              await look('set up a player', () => tap(find.text(l10n.setUp)));
            case Tool.slowMotion:
          }
        }
        await look('player again', () => tap(player));
        await look('film', () async {
          final close = find.byIcon(Icons.close);
          if (find.byIcon(Icons.folder_open).evaluate().isEmpty) await tap(close);
          await rest();
          files.next = [filmAddress];
          await tap(find.byIcon(Icons.folder_open));
          await rest();
          mpv.status!.add(film());
        });
        final controls = controlsOf(tester);
        for (final panel in Panel.values) {
          await look('film, ${panel.name}', () async => controls.toggle(panel));
          await scroll();
          await look('film', () async => controls.toggle(null));
        }
        expect(wrong, isEmpty, reason: wrong.join('\n'));
      });
    }
  }
}
