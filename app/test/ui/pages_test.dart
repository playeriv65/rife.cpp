// Every page in narrow and wide windows and all languages, with the letters of the system at double size and with the bars and the camera of a phone: nothing is
// wider or higher than its place, or behind what the system shows.
//   PICTURES=<folder> flutter test test/ui/pages_test.dart      also a picture of every page; DARK=1: of the dark ones

import 'dart:async';
import 'dart:io';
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

import '../support/memory_browsers.dart';
import '../support/memory_comparisons.dart';
import '../support/memory_handheld.dart';
import '../support/memory_log.dart';
import '../support/memory_player.dart';
import '../support/memory_reports.dart';
import '../support/memory_rife.dart';
import '../support/memory_web_pages.dart';
import '../support/pictures.dart';
import '../support/pinned_files.dart';
import 'phone_test.dart' show controlsOf, film, filmAddress;

enum _Kind { computer, phone, browser, extension }

/// What the system covers of a phone with these bars, and what is left of it beside a film, which hides them.
typedef _Edges = ({EdgeInsets page, EdgeInsets film});
const _Edges _none = (page: EdgeInsets.zero, film: EdgeInsets.zero);
const _Edges _gestures = (page: EdgeInsets.only(top: 40, bottom: 16), film: EdgeInsets.only(top: 40));
const _Edges _buttons = (page: EdgeInsets.only(top: 40, bottom: 48), film: EdgeInsets.only(top: 40));
const _Edges _lyingGestures = (page: EdgeInsets.only(left: 40, top: 24, bottom: 16), film: EdgeInsets.only(left: 40));

/// The camera at the other side, where the panels are.
const _Edges _lyingOver = (page: EdgeInsets.only(right: 40, top: 24, bottom: 16), film: EdgeInsets.only(right: 40));
const _Edges _lyingButtons = (page: EdgeInsets.only(left: 40, top: 24, right: 48), film: EdgeInsets.only(left: 40));
const _Edges _tablet = (page: EdgeInsets.only(top: 24, bottom: 48), film: EdgeInsets.zero);

/// The size of the window, what it is, how large the letters are, and what the system covers.
const _windows = [
  (Size(363, 792), _Kind.phone, 1.0, _gestures),
  (Size(412, 915), _Kind.phone, 1.0, _buttons),
  (Size(792, 363), _Kind.phone, 1.0, _lyingGestures),
  (Size(792, 364), _Kind.phone, 1.0, _lyingOver),
  (Size(915, 412), _Kind.phone, 1.0, _lyingButtons),
  (Size(712, 1138), _Kind.phone, 1.0, _tablet),
  (Size(320, 568), _Kind.phone, 2.0, _none),
  (Size(412, 915), _Kind.phone, 2.0, _gestures),
  (Size(915, 412), _Kind.phone, 2.0, _lyingGestures),
  (Size(360, 740), _Kind.phone, 2.0, _buttons),
  (Size(600, 960), _Kind.phone, 2.0, _tablet),
  (Size(700, 300), _Kind.phone, 2.0, _none),
  (Size(400, 800), _Kind.browser, 2.0, _none),
  (Size(400, 800), _Kind.extension, 2.0, _none),
  (Size(500, 400), _Kind.computer, 2.0, _none),
  (Size(800, 600), _Kind.computer, 2.0, _none),
  (Size(1000, 640), _Kind.computer, 2.0, _none),
  (Size(1280, 720), _Kind.computer, 2.0, _none),
  (Size(1920, 1080), _Kind.computer, 2.0, _none),
  (Size(1280, 720), _Kind.browser, 2.0, _none),
];

/// The height that Android asks for. Short choices beside each other may be narrower: seven speeds are one line.
const _finger = MinimumTapTargetGuideline(
  size: Size(36, 48),
  link: 'https://support.google.com/accessibility/android/answer/7101858',
);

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
  setUpAll(loadFonts);

  for (final (size, kind, letters, edges) in _windows) {
    for (final locale in L10n.supportedLocales) {
      final name = '${kind.name} ${size.width.round()} x ${size.height.round()}, letters ${letters.round()}, $locale';
      final system = kind == _Kind.computer ? TargetPlatform.windows : TargetPlatform.android;
      testWidgets(name, variant: TargetPlatformVariant.only(system), (tester) async {
        final app = GlobalKey();
        final l10n = lookupL10n(locale);
        final rife = MemoryRife(),
            files = PinnedFiles(),
            handheld = MemoryHandheld(),
            mpv = MemoryPlayer(),
            web = MemoryWebPages();
        addTearDown(handheld.close);
        addTearDown(web.end);
        final parts = await memoryBrowser(web);
        rife.players = (action, _, {required dryRun}) => {'items': _players()};
        final asked = StreamController<AskedReport>();
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        void cover(EdgeInsets edges) {
          final padding = FakeViewPadding(left: edges.left, top: edges.top, right: edges.right, bottom: edges.bottom);
          tester.view
            ..padding = padding
            ..viewPadding = padding;
        }

        cover(edges.page);
        final semantics = tester.ensureSemantics();
        addTearDown(tester.view.reset);
        tester.platformDispatcher
          ..textScaleFactorTestValue = letters
          ..platformBrightnessTestValue = Platform.environment['DARK'] == null ? Brightness.light : Brightness.dark
          ..localesTestValue = [locale]
          ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAllTestValues);

        // All of them at once, each with its page
        var page = 'start', taken = 0;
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
          await takePicture(tester, app, '$name, ${'${taken++}'.padLeft(2, '0')} $at');
          if (tester.takeException() case final error?) wrong.add('$page: ${'$error'.split('\n').first}');
          for (final element in find.byType(RichText).evaluate()) {
            final text = element.renderObject! as RenderParagraph;
            if (!text.hasSize) continue; // of a page below
            // What scrolls is behind a bar for a moment, but not at its end; letters of twice the size may scroll sideways
            final EdgeInsets(:left, :top, :right, :bottom) = MediaQueryData.fromView(tester.view).padding;
            final place = MatrixUtils.transformRect(text.getTransformTo(null), Offset.zero & text.size),
                scrolls = Scrollable.maybeOf(element) != null;
            if (place.top < size.height &&
                ((!scrolls || letters == 1) && (place.left < left || place.right > size.width - right) ||
                    !scrolls && place.top < top ||
                    (!scrolls || at.endsWith('end')) && place.bottom > size.height - bottom)) {
              wrong.add('$page: behind what the system shows, "${text.text.toPlainText()}" at $place');
            }
            if (text.size.width < 1 && text.text.toPlainText().trim().isNotEmpty) {
              wrong.add('$page: no room for "${text.text.toPlainText()}"');
            }
            // Names of files may end in dots, everything else is read to its end, and no word is broken in two
            if (text.overflow == TextOverflow.ellipsis) continue;
            final said = text.text.toPlainText();
            // Nor names that somebody else has given, or the words on the pictures of a comparison, which are cut with them
            final given =
                said.contains('.mkv') ||
                said.contains('.vpy') ||
                RegExp(r'\w{20}').hasMatch(said) ||
                said == l10n.fps('24');
            if (given || said.length < 2) continue;
            // Chinese breaks behind every sign
            if (text.softWrap && RegExp('[\u4e00-\u9fff]').hasMatch(said)) continue;
            final needed = text.softWrap
                ? text.getMinIntrinsicWidth(double.infinity)
                : text.getMaxIntrinsicWidth(double.infinity);
            if (needed > text.size.width + 1) wrong.add('$page: too narrow for "${text.text.toPlainText()}"');
          }
          if (find.byType(NavigationBar).evaluate().isNotEmpty) {
            final height = tester.getSize(find.byType(NavigationBar)).height;
            final below = MediaQueryData.fromView(tester.view).padding.bottom;
            if (height != 80 + below) wrong.add('$page: the bar below is $height high');
          }
          // A text that can be selected is no button
          if (kind == _Kind.phone && letters == 1 && at != 'about') {
            final large = await _finger.evaluate(tester);
            if (!large.passed) wrong.add('$page: too small for a finger, ${large.reason}');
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

        /// The end of the longest list, where the last line is above what the system covers.
        Future<void> end() async {
          for (final list in find.byType(Scrollable).evaluate().toList()) {
            if (!list.mounted) continue; // it was in another one that has scrolled
            final position = ((list as StatefulElement).state as ScrollableState).position;
            if (position.axis == Axis.horizontal) continue;
            // A list learns how long it is on the way
            while (position.pixels < position.maxScrollExtent) {
              position.jumpTo(position.maxScrollExtent);
              await tester.pump();
            }
          }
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
          RepaintBoundary(
            key: app,
            child: PanelApp(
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
              browserParts: kind == _Kind.phone ? parts : null,
              browser: kind == _Kind.browser || kind == _Kind.extension,
              extension: kind == _Kind.extension,
              onDownloads: kind == _Kind.browser || kind == _Kind.extension ? () {} : null,
              setsUpPlayers: kind == _Kind.computer,
              browsers: kind == _Kind.computer ? MemoryBrowsers() : null,
            ),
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
        await look('device, end', end);
        await look('device, copied', () => tap(find.text(l10n.copyForIssue)));
        await scroll();
        await look('device, slower', () => tap(find.text(l10n.measureAgain)));
        await look('question', () async => rife.speedTests.last.fail('device_failed'));
        await look('device, failed');
        await look('report', () async => asked.add((about: 'device', closed: () {})));

        await look('player, failed', () => tap(player));
        await scroll();
        await look('player, link', () => tap(find.byIcon(Icons.link)));
        if (kind == _Kind.phone) {
          await look('player, keyboard', () async {
            tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4);
            cover(edges.page.copyWith(bottom: 0));
          });
          tester.view.viewInsets = FakeViewPadding.zero;
          cover(edges.page);
        }

        await look('settings', () => tap(settings));
        await look('settings, end', end);
        await scroll();
        await look('about', () => tap(find.text(l10n.about)));

        for (final tool in Tool.values) {
          await look('tools', () => tap(tools));
          await scroll();
          final card = find.text(tool.label(l10n));
          if (card.evaluate().isEmpty) continue;
          if (tool == Tool.browser) {
            await look('browser', () => tap(card));
            await look('browser, page', () async {
              await tap(find.text('YouTube'));
              web.say(
                'https://m.youtube.com/watch?v=0123456789',
                title: 'A film with a long name',
                back: true,
                makes: true,
              );
            });
            await look('browser, menu', () => tap(find.byTooltip(l10n.menu)));
            await look('browser, menu, end', end);
            await look('browser, bookmark', () => tap(find.text(l10n.addBookmark)));
            await look('browser, tabs', () => tap(find.byTooltip(l10n.tabs)));
            await tap(find.byTooltip(l10n.back));
            await rest();
            for (final list in [l10n.bookmarks, l10n.history, l10n.webDownloads]) {
              await tap(find.byTooltip(l10n.menu));
              await rest();
              await look('browser, $list', () => tap(find.text(list).last));
              await tap(find.byTooltip(l10n.back));
              await rest();
            }
            await look('browser, no https', () async => web.say('https://m.youtube.com/', problem: 'no_https'));
            await look('browser, old WebView', () async => web.say('https://m.youtube.com/', problem: 'old'));
            await look('browser, incognito', () async {
              await tap(find.byTooltip(l10n.menu));
              await rest();
              await tap(find.text(l10n.incognitoTab));
            });
            await tap(find.byIcon(Icons.close));
            await rest();
            continue;
          }
          await look(tool.name, () => tap(card));
          await look('${tool.name}, end', end);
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
              await look('jobs, end', end);
              await scroll();
            case Tool.compare:
              files.next = ['/v/A film with a long name (2024) 1080p.mkv'];
              await look('compare, one', () => tap(find.text(l10n.chooseFile)));
              await look('compare, two', () => tap(find.text(l10n.chooseFile).last));
            case Tool.players:
              await look('set up a player', () => tap(find.text(l10n.setUp)));
            case Tool.browsers:
              await look('install the extension', () => tap(find.text(l10n.install)));
              await look('install the extension, end', end);
              await scroll();
            case Tool.slowMotion:
            case Tool.slowMotion || Tool.browser:
          }
        }
        await look('player again', () => tap(player));
        await look('film', () async {
          cover(edges.film);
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
          await look('film, ${panel.name}, end', end);
          await scroll();
          await look('film', () async => controls.toggle(null));
        }
        await look('film, performance', () async => controls.togglePerformance());
        semantics.dispose();
        expect(wrong, isEmpty, reason: wrong.join('\n'));
      });
    }
  }
}
