import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/web_page.dart';
import '../ports/store.dart';

/// What the browser keeps: bookmarks, history, downloads and the tabs that were open. Nothing of an incognito tab comes here.
class WebLibrary extends ChangeNotifier {
  static const _longest = 2000;

  final Store _store;
  final Json _values;
  final DateTime Function() _now;
  Future<void> _writing = Future.value();
  WebLibrary._(this._store, this._values, this._now);

  static Future<WebLibrary> load(Store store, {DateTime Function() now = DateTime.now}) async =>
      WebLibrary._(store, await store.read(), now);

  /// The newest first.
  late final List<WebPage> _history = _read('history', WebPage.from);
  late final List<WebPage> _bookmarks = _read('bookmarks', WebPage.from);
  late final List<WebDownload> _downloads = _read('downloads', WebDownload.from);
  List<WebPage> get history => List.unmodifiable(_history);
  List<WebPage> get bookmarks => List.unmodifiable(_bookmarks);
  List<WebDownload> get downloads => List.unmodifiable(_downloads);

  /// The tabs of last time, and which one was seen.
  late final List<WebPage> tabs = _read('tabs', WebPage.from);
  int get tab => _values['tab'] is int ? _values['tab']! as int : 0;
  void keepTabs(List<WebPage> tabs, int tab) {
    _values['tab'] = tab;
    _keep('tabs', [for (final page in tabs) page.json], tells: false);
  }

  List<T> _read<T>(String name, T? Function(Object?) from) => [
    for (final entry in _values[name] is List ? _values[name]! as List<Object?> : const <Object?>[]) ?from(entry),
  ];

  void _keep(String name, List<Json> entries, {bool tells = true}) {
    _values[name] = entries;
    _writing = _writing.then((_) => _store.write({..._values}));
    if (tells) notifyListeners();
  }

  void _keepHistory() => _keep('history', [for (final page in _history) page.json]);

  /// A page counts once a day, at the last time. Its title may come later.
  void visited(String address, String title) {
    final now = _now();
    _history
      ..removeWhere((page) => page.address == address && page.sameDay(now))
      ..insert(0, WebPage(address, title, now));
    if (_history.length > _longest) _history.removeRange(_longest, _history.length);
    _keepHistory();
  }

  void forget(WebPage page) {
    _history.remove(page);
    _keepHistory();
  }

  void forgetAll() {
    _history.clear();
    _keepHistory();
  }

  bool isBookmark(String address) => _bookmarks.any((page) => page.address == address);
  void setBookmark(String address, String title, {required bool on}) {
    if (on == isBookmark(address)) return;
    on
        ? _bookmarks.insert(0, WebPage(address, title, _now()))
        : _bookmarks.removeWhere((page) => page.address == address);
    _keep('bookmarks', [for (final page in _bookmarks) page.json]);
  }

  void downloaded(int id, String name, String address) {
    _downloads.insert(0, WebDownload(id, name, address, _now()));
    _keepDownloads();
  }

  /// Out of the list; the file stays.
  void forgetDownload(WebDownload download) {
    _downloads.remove(download);
    _keepDownloads();
  }

  void _keepDownloads() => _keep('downloads', [for (final download in _downloads) download.json]);

  /// Pages that were seen or kept and have [text] in their title or address.
  List<WebPage> like(String text, {int most = 4}) {
    final wanted = text.trim().toLowerCase();
    if (wanted.isEmpty) return const [];
    final found = <String, WebPage>{};
    for (final page in _bookmarks.followedBy(_history)) {
      if (found.length == most) break;
      if ('${page.title}\n${page.address.replaceFirst('https://', '')}'.toLowerCase().contains(wanted)) {
        found.putIfAbsent(page.address, () => page);
      }
    }
    return found.values.toList();
  }
}
