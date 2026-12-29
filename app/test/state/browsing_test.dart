import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/model/web_site.dart';
import 'package:rife_panel/src/state/browsing.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/state/speed_test.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';
import '../support/memory_web_pages.dart';

void main() {
  late MemoryWebPages pages;
  late MemoryStore store;
  late Preferences preferences;
  late BrowserParts parts;
  late Browsing browsing;

  Future<void> begin() async {
    pages = MemoryWebPages();
    parts = await memoryBrowser(pages, store: store);
    browsing = memoryBrowsing(parts, preferences);
    await pumpEventQueue();
    pages.calls.clear();
  }

  setUp(() async {
    store = MemoryStore();
    preferences = await Preferences.load(MemoryStore({'level': 'smooth', 'volume': 50}));
    await begin();
  });

  /// As the page itself would tell it.
  Future<void> loaded(String address, {String title = ''}) async {
    pages.say(address, title: title);
    await pumpEventQueue();
  }

  test('an icon on the home screen that starts the app waits for the list of sites', () async {
    browsing.dispose();
    pages
      ..calls.clear()
      ..list = const [WebSite('Films', 'https://films.com/', desktop: true)];
    browsing = memoryBrowsing(parts, preferences)..show('https://films.com/?tab=feed');
    await pumpEventQueue();
    expect(pages.calls, ['open 1 https://films.com/?tab=feed, desktop']);
    expect(pages.shown, 1);
  });

  test('each tab has its page, and closing one shows the one before', () async {
    browsing.open('https://a.com/');
    await loaded('https://a.com/', title: 'A');
    browsing.add(address: 'https://b.com/');
    await loaded('https://b.com/', title: 'B');
    expect(browsing.tabs.map((tab) => tab.title), ['A', 'B']);
    expect(pages.calls, ['open 1 https://a.com/', 'open 2 https://b.com/']);
    browsing.remove(browsing.tab);
    await pumpEventQueue();
    expect(browsing.address, 'https://a.com/');
    expect(pages.shown, 1);
    expect(pages.calls.last, 'drop 2');
    browsing.remove(browsing.tab);
    expect(browsing.tabs.single.address, isNull);
  });

  test('an empty tab is used before there is another one', () {
    browsing.add();
    expect(browsing.tabs, hasLength(1));
    browsing.add(incognito: true);
    expect(browsing.tabs, hasLength(2));
    expect(browsing.tab.incognito, isTrue);
  });

  test('tabs are there again at the next start and load when they are chosen', () async {
    browsing.open('https://a.com/');
    await loaded('https://a.com/', title: 'A');
    browsing.add(address: 'https://b.com/');
    await loaded('https://b.com/', title: 'B');
    browsing.add(address: 'https://secret.com/', incognito: true);
    await loaded('https://secret.com/', title: 'S');
    browsing.select(browsing.tabs[1]);
    await pumpEventQueue();
    browsing.dispose();
    await begin();
    expect(browsing.tabs.map((tab) => tab.title), ['A', 'B']);
    expect(browsing.address, 'https://b.com/');
    browsing.select(browsing.tabs.first);
    await pumpEventQueue();
    expect(pages.calls, ['open 1 https://a.com/']);
  });

  test('an incognito tab leaves nothing behind', () async {
    browsing.add(address: 'https://secret.com/', incognito: true);
    await pumpEventQueue();
    expect(pages.calls, ['open 2 https://secret.com/, incognito']);
    await loaded('https://secret.com/', title: 'S');
    pages.signs.add((2, Uint8List(3)));
    await pumpEventQueue();
    expect(browsing.iconOf(browsing.tab), isNotNull);
    expect(parts.icons.of('secret.com'), isNull);
    browsing.frames = false;
    expect(browsing.frames, isFalse);
    expect(pages.starts(2, 'secret.com'), isFalse);
    expect(pages.starts(1, 'secret.com'), isTrue);
    await browsing.download((tab: 2, address: 'https://secret.com/x', name: 'x', type: '', bytes: null));
    expect(parts.library.history, isEmpty);
    expect(parts.library.downloads, isEmpty);
    expect(preferences['web_frames'], isNull);
    browsing.remove(browsing.tab);
    expect(pages.calls.last, 'forget');
    expect('${store.values}', isNot(contains('secret')));
  });

  test('a page that is there is in the history, one that is on its way is not', () async {
    browsing.open('https://a.com/');
    await pumpEventQueue();
    pages.say('https://a.com/', progress: 0.4);
    await pumpEventQueue();
    expect(parts.library.history, isEmpty);
    await loaded('https://a.com/', title: 'A');
    expect(parts.library.history.single.title, 'A');
  });

  test('only a few pages stay in memory', () async {
    for (final name in ['a', 'b', 'c', 'd', 'e']) {
      browsing.add(address: 'https://$name.com/');
      await pumpEventQueue();
      await loaded('https://$name.com/', title: name);
    }
    expect(pages.calls, contains('drop 1'));
    pages.calls.clear();
    browsing.select(browsing.tabs.first);
    await pumpEventQueue();
    expect(pages.calls, containsAll(['open 1 https://a.com/', 'drop 2']));
    expect(browsing.tab.title, 'a');
  });

  test('a page opens another one beside it and closes it again', () async {
    browsing.open('https://a.com/');
    await loaded('https://a.com/');
    final id = pages.opens(1);
    expect(browsing.tab.id, id);
    pages.shown = id;
    await loaded('https://login.com/');
    expect(pages.calls, ['open 1 https://a.com/']);
    pages.gone.add(id);
    await pumpEventQueue();
    expect(browsing.address, 'https://a.com/');
  });

  test('an icon on the home screen finds the tab that is there', () async {
    browsing.open('https://a.com/');
    await loaded('https://a.com/');
    browsing
      ..add()
      ..show('https://a.com/');
    expect(browsing.tab, browsing.tabs.first);
    browsing.show('https://b.com/');
    expect(browsing.tabs, hasLength(2));
  });

  group('our player gets the network and the level of the films', () {
    late MemoryRife rife;
    late SpeedTest speedTest;

    Future<void> start(Map<String, Object?> chosen) async {
      rife = MemoryRife();
      preferences = await Preferences.load(MemoryStore(chosen));
      final models = Models(rife, preferences, () {});
      speedTest = SpeedTest(rife, preferences, models);
      browsing.dispose();
      browsing = Browsing(parts, preferences, models, speedTest);
      await pumpEventQueue();
    }

    test('the preset by its name before the speed test, and what that found after it', () async {
      await start({'level': 'smooth'});
      expect(pages.films!.model, endsWith('.gguf'));
      expect(pages.films!.levels, [(lines: 0, level: 'smooth')]);
      speedTest.run();
      await pumpEventQueue();
      rife.speedTests.single.finishTest();
      await pumpEventQueue();
      expect(pages.films!.levels, [
        for (final size in speedTest.sizes) (lines: size.lines, level: 'max-${size.of(Preset.smooth)}'),
      ]);
      expect(pages.films!.levels, hasLength(greaterThan(1)));
      preferences['level'] = '720/4';
      await pumpEventQueue();
      expect(pages.films!.levels, [(lines: 0, level: '720/4')]);
    });

    test('nothing where the GPU computes wrong pictures', () async {
      await start({});
      speedTest.run();
      await pumpEventQueue();
      rife.speedTests.single.fail('wrong_picture');
      await pumpEventQueue();
      expect(pages.films, isNull);
    });
  });

  test('our player gets the network and the levels of the presets on this phone', () async {
    final rife = MemoryRife();
    final models = Models(rife, preferences, () {});
    final speedTest = SpeedTest(rife, preferences, models);
    browsing = Browsing(parts, preferences, models, speedTest);
    expect(pages.films, isNull);
    await pumpEventQueue();
    final model = models.current!.file!;
    expect(pages.films!.model, model);
    expect(pages.films!.levels, [(lines: 0, level: 'smooth')], reason: 'nobody has timed the GPU');

    unawaited(speedTest.run());
    await pumpEventQueue();
    rife.speedTests.single.finishTest();
    await pumpEventQueue();
    expect(pages.films!.levels.map((size) => size.lines), speedTest.sizes.map((size) => size.lines));
    final hd = pages.films!.levels.firstWhere((size) => size.lines == 1080);
    expect(hd.level, 'max-${speedTest.speedsFor(1080)!.of(Preset.smooth)}');

    preferences['level'] = '720/4';
    await pumpEventQueue();
    expect(pages.films!.levels, [(lines: 0, level: '720/4')]);
  });

  test('a GPU that computes wrong pictures gets no films of pages', () async {
    final rife = MemoryRife();
    final models = Models(rife, preferences, () {});
    final speedTest = SpeedTest(rife, preferences, models);
    browsing = Browsing(parts, preferences, models, speedTest);
    unawaited(speedTest.run());
    await pumpEventQueue();
    expect(pages.films, isNotNull);
    rife.speedTests.single.fail('wrong_picture');
    await pumpEventQueue();
    expect(pages.films, isNull);
  });
}
