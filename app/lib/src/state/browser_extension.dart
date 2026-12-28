import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/found_browser.dart';
import '../ports/browsers.dart';
import 'preferences.dart';

/// Our extension in the browsers of the user.
class BrowserExtension extends ChangeNotifier {
  final Browsers _browsers;
  final Preferences _preferences;

  /// The page of the extension in the store of a browser, once it is there. Such a browser gets it from there.
  final Map<BrowserKind, String> stores;
  BrowserExtension(this._browsers, this._preferences, {this.stores = const {}});

  /// The browsers that have told that they loaded it, by name.
  static const _key = 'extension_in';

  /// null before the first look.
  List<FoundBrowser>? get all => _all;
  List<FoundBrowser>? _all;

  String get folder => _browsers.folder;
  Placed _placed = Placed.nowhere;

  /// The one in which a person is installing it.
  BrowserKind? get waiting => _waiting;
  BrowserKind? _waiting;
  Future<void> Function()? _close;

  /// Whether browsers have to be started again for the files of this version.
  bool get renewed => _renewed;
  bool _renewed = false;

  /// Why the files could not be written.
  Object? get failure => _failure;
  Object? _failure;

  bool _has(BrowserKind kind) => (_preferences[_key] as List? ?? const []).contains(kind.name);
  bool has(BrowserKind kind) => _placed != Placed.nowhere && _has(kind);

  /// Whether this program brings a newer one than the browsers have.
  bool get old => _placed == Placed.old && BrowserKind.values.any(_has);

  Future<void> look() async {
    _all = await _browsers.find();
    if (_all!.isNotEmpty) _placed = await _browsers.placed();
    notifyListeners();
  }

  Future<void> openStore(FoundBrowser browser) => _browsers.open(browser, stores[browser.kind]);

  /// Puts the files into their place, opens the browser and waits until the extension answers from there.
  Future<void> install(FoundBrowser browser) => _write(() async {
    await cancel();
    await _browsers.place();
    _close = await _browsers.listen(_heard);
    _waiting = browser.kind;
    notifyListeners();
    await _browsers.open(browser);
  });

  Future<void> cancel() async {
    final close = _close;
    _close = _waiting = null;
    notifyListeners();
    await close?.call();
  }

  Future<void> renew() => _write(() async {
    await _browsers.place();
    _renewed = true;
  });

  Future<void> _write(Future<void> Function() work) async {
    _failure = null;
    try {
      await work();
    } on Exception catch (e) {
      _failure = e;
    }
    await look();
  }

  void _heard(BrowserKind kind) {
    if (!_has(kind)) _preferences[_key] = [...?_preferences[_key] as List?, kind.name];
    unawaited(cancel());
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_close?.call());
    super.dispose();
  }
}
