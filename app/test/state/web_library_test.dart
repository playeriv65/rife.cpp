import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/state/web_library.dart';

import '../support/memory_player.dart';

void main() {
  late MemoryStore store;
  late WebLibrary library;
  var now = DateTime(2026, 12, 28, 12);
  setUp(() async {
    store = MemoryStore();
    library = await WebLibrary.load(store, now: () => now);
  });

  test('a page that is seen again moves to the top of the history', () async {
    library
      ..visited('https://a.com/', 'A')
      ..visited('https://b.com/', 'B')
      ..visited('https://a.com/', 'A now');
    expect(library.history.map((page) => page.title), ['A now', 'B']);
    // The same page yesterday is another entry
    now = now.add(const Duration(days: 1));
    library.visited('https://a.com/', 'A');
    expect(library.history, hasLength(3));
    await pumpEventQueue();
    final again = await WebLibrary.load(store, now: () => now);
    expect(again.history.map((page) => page.address), ['https://a.com/', 'https://a.com/', 'https://b.com/']);
  });

  test('a title that comes later belongs to the visit', () {
    library
      ..visited('https://a.com/', '')
      ..visited('https://a.com/', 'A');
    expect(library.history.single.title, 'A');
  });

  test('bookmarks are kept once', () {
    library.setBookmark('https://a.com/', 'A', on: true);
    library.setBookmark('https://a.com/', 'A', on: true);
    expect(library.bookmarks, hasLength(1));
    expect(library.isBookmark('https://a.com/'), isTrue);
    library.setBookmark('https://a.com/', '', on: false);
    expect(library.bookmarks, isEmpty);
  });

  test('what fits the words comes from bookmarks first, each address once', () {
    library
      ..visited('https://films.com/new', 'New films')
      ..visited('https://b.com/', 'Films of B')
      ..visited('https://c.com/', 'C')
      ..setBookmark('https://b.com/', 'Films of B', on: true);
    expect(library.like('films').map((page) => page.address), ['https://b.com/', 'https://films.com/new']);
    expect(library.like('  '), isEmpty);
  });

  test('damaged entries are left out', () async {
    final library = await WebLibrary.load(
      MemoryStore({
        'history': [
          {'address': 'https://a.com/', 'title': 'A', 'at': 5},
          {'address': 3},
          'x',
        ],
        'bookmarks': 7,
      }),
    );
    expect(library.history.single.title, 'A');
    expect(library.bookmarks, isEmpty);
  });
}
