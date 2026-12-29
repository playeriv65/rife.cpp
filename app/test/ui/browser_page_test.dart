import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/l10n/generated/app_localizations.dart';
import 'package:rife_panel/src/state/browsing.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/ui/browser/browser_page.dart';

import '../support/memory_player.dart';
import '../support/memory_web_pages.dart';

void main() {
  late MemoryWebPages pages;
  late Preferences preferences;
  late BrowserParts parts;
  late Browsing browsing;

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    pages = MemoryWebPages();
    addTearDown(pages.end);
    preferences = await Preferences.load(MemoryStore({'level': 'smooth', 'volume': 50}));
    parts = await memoryBrowser(pages);
    browsing = memoryBrowsing(parts, preferences);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: BrowserPage(browsing: browsing),
      ),
    );
    await tester.pumpAndSettle();
    pages.calls.clear();
  }

  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> loaded(
    WidgetTester tester,
    String address, {
    String title = '',
    bool back = false,
    bool full = false,
  }) async {
    pages.say(address, title: title, back: back, full: full);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String text) async {
    await press(tester, find.byTooltip('菜单'));
    expect(pages.covered, isTrue);
    await press(tester, find.text(text));
  }

  testWidgets('the performance monitor has one switch for all pages, which is kept', (tester) async {
    await open(tester);
    await choose(tester, '显示性能监控');
    expect(pages.settings, {'level': 'smooth', 'monitor': true});
    expect(preferences['monitor'], isTrue);
    expect(pages.covered, isFalse);

    await press(tester, find.byTooltip('菜单'));
    final line = find.widgetWithText(ListTile, '显示性能监控');
    expect(tester.widget<Switch>(find.descendant(of: line, matching: find.byType(Switch))).value, isTrue);
    await press(tester, line);
    expect(pages.settings, {'level': 'smooth', 'monitor': false});
  });

  testWidgets('a site is opened, gets new frames at once and goes to the home screen', (tester) async {
    await open(tester);
    await tester.tap(find.text('微博'));
    await tester.pump();
    expect(pages.calls, ['open 1 https://m.weibo.cn/']);
    expect(pages.settings, {'level': 'smooth'});
    expect(pages.starts(1, 'm.weibo.cn'), isTrue);

    await loaded(tester, 'https://m.weibo.cn/detail/1');
    expect(find.text('weibo.cn'), findsOneWidget);
    expect(pages.placed!.width, 400);
    pages.calls.clear();
    await choose(tester, '添加到桌面');
    expect(pages.covered, isFalse);
    await press(tester, find.byTooltip('刷新'));
    expect(pages.calls, ['pin 微博 https://m.weibo.cn/detail/1', 'reload']);
  });

  testWidgets('the field for the address is filled as high on the first page as on a site', (tester) async {
    await open(tester);
    double high() => tester
        .getSize(find.descendant(of: find.byType(InputDecorator), matching: find.byType(CustomPaint)).first)
        .height;
    final first = high();
    browsing.open('https://x.com');
    await loaded(tester, 'https://x.com/');
    expect(first, kMinInteractiveDimension);
    expect(high(), first);
  });

  testWidgets('the page is where it will be, also while its route slides in', (tester) async {
    await open(tester);
    browsing.open('https://x.com');
    await loaded(tester, 'https://x.com/');
    expect(pages.placed!.left, 0);
    final place = pages.placed;
    pages.placed = null;
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => BrowserPage(browsing: browsing))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    pages.say('https://x.com/', title: 'x'); // the page is built anew on the way
    await tester.pumpAndSettle();
    expect(pages.placed, place);
  });

  testWidgets('what is chosen for a site holds for it alone', (tester) async {
    await open(tester);
    browsing.open('https://m.youtube.com/');
    await tester.pump();
    await loaded(tester, 'https://m.youtube.com/');
    pages.calls.clear();
    await press(tester, find.byTooltip('补帧'));
    expect(pages.calls, ['frames false']);
    expect(pages.starts(1, 'www.youtube.com'), isFalse);
    expect(pages.starts(1, 'x.com'), isTrue);
    await tester.tap(find.byTooltip('菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('电脑版网页'));
    await tester.pump();
    expect(pages.calls.last, 'open 1 https://m.youtube.com/, desktop');
    expect(browsing.desktopOn('youtube.com', incognito: false), isTrue);
    expect(browsing.desktopOn('x.com', incognito: false), isFalse);
    preferences['level'] = 'quality';
    expect(pages.settings!['level'], 'quality');
  });

  testWidgets('back leaves the full screen, then the page, then the site', (tester) async {
    await open(tester);
    browsing.open('https://x.com');
    await tester.pump();
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await loaded(tester, 'https://x.com/a', back: true, full: true);
    expect(find.byType(TextField), findsNothing);
    await back();
    await loaded(tester, 'https://x.com/a', back: true);
    await back();
    await loaded(tester, 'https://x.com/');
    await back();
    expect(pages.calls.skip(1), ['leaveFull', 'back', 'drop 1']);
    expect(find.text('YouTube'), findsOneWidget);
  });

  testWidgets('words that are typed are searched for, with suggestions', (tester) async {
    await open(tester);
    parts.library.setBookmark('https://a.com/film', '补帧 A', on: true);
    await press(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), '补帧');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(pages.covered, isTrue);
    expect(find.text('a.com/film'), findsOneWidget);
    await tester.tap(find.text('补帧 software'));
    await tester.pump();
    expect(pages.calls.single, startsWith('open 1 https://www.bing.com/search?q='));
    await tester.pump();
    expect(pages.covered, isFalse);
  });

  testWidgets('nothing that is typed in an incognito tab, and no address, is asked about', (tester) async {
    await open(tester);
    final asked = (parts.suggestions as MemorySuggestions).asked;
    await press(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'example.com/a');
    await tester.pump(const Duration(seconds: 1));
    browsing.add(incognito: true);
    await tester.enterText(find.byType(TextField), '补帧');
    await tester.pump(const Duration(seconds: 1));
    expect(asked, isEmpty);
  });

  testWidgets('tabs, bookmarks and history lead back to their pages', (tester) async {
    await open(tester);
    browsing.open('https://a.com/');
    await tester.pump();
    await loaded(tester, 'https://a.com/', title: 'Page A');
    await choose(tester, '添加书签');
    await choose(tester, '新标签页');
    expect(find.text('Page A'), findsOneWidget); // among the bookmarks of the first page
    browsing.open('https://b.com/');
    await tester.pump();
    await loaded(tester, 'https://b.com/', title: 'Page B');
    await press(tester, find.byTooltip('标签页'));
    expect(find.text('Page B'), findsOneWidget);
    await press(tester, find.text('Page A'));
    expect(browsing.address, 'https://a.com/');
    await choose(tester, '历史记录');
    expect(find.text('今天'), findsOneWidget);
    await tester.tap(find.text('Page B'));
    await tester.pump();
    expect(browsing.address, 'https://b.com/');
    await loaded(tester, 'https://b.com/', title: 'Page B');
    expect(pages.covered, isFalse);
  });

  testWidgets('many tabs: two beside each other on a phone, and the one that is open is in sight', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(363, 792); // of a OnePlus 15
    for (var i = 1; i <= 13; ++i) {
      browsing.add(address: 'https://a.com/$i');
      await loaded(tester, 'https://a.com/$i', title: 'Page $i');
    }
    await press(tester, find.byTooltip('标签页'));
    final last = tester.getRect(find.byKey(ValueKey(browsing.tab.id)));
    expect(last.width, lessThan(200));
    expect(last.bottom, lessThanOrEqualTo(792));
    await press(tester, find.byTooltip('返回').hitTestable());
    browsing.select(browsing.tabs.first);
    await press(tester, find.byTooltip('标签页'));
    expect(find.text('Page 1').hitTestable(), findsOneWidget);
  });

  testWidgets('a file is loaded after a yes', (tester) async {
    await open(tester);
    browsing.open('https://a.com/');
    await tester.pump();
    await loaded(tester, 'https://a.com/');
    pages.calls.clear();
    pages.offered.add((
      tab: 1,
      address: 'https://a.com/film.mp4',
      name: 'film.mp4',
      type: 'video/mp4',
      bytes: 12000000,
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('12.0 MB'), findsOneWidget);
    await press(tester, find.text('下载'));
    expect(pages.calls, ['download film.mp4']);
    await tester.tap(find.byTooltip('菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载内容'));
    await tester.pumpAndSettle();
    expect(find.text('3.0 MB / 12 MB'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a link that is held opens in a new tab', (tester) async {
    await open(tester);
    browsing.open('https://a.com/');
    await tester.pump();
    await loaded(tester, 'https://a.com/');
    pages.links.add('https://b.com/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('在新标签页中打开'));
    await tester.pump(const Duration(seconds: 1));
    expect(browsing.tabs, hasLength(2));
    expect(browsing.address, 'https://b.com/');
  });

  testWidgets('held sideways everything is in one line', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(800, 360);
    browsing.open('https://a.com/');
    await tester.pump();
    await loaded(tester, 'https://a.com/');
    expect(tester.getCenter(find.byTooltip('菜单')).dy, tester.getCenter(find.byType(TextField)).dy);
    expect(pages.placed!.height, greaterThan(300));
  });
}
