import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/web_site.dart';
import '../ports/web_pages.dart';

/// The signs of web sites: those of the first page from the site itself, all others from its pages.
class SiteIcons extends ChangeNotifier {
  final IconStore _store;
  SiteIcons(this._store);

  final _icons = <String, Uint8List?>{};

  /// By host, of the sites of the first page.
  final _listed = <String, String>{};

  void list(Iterable<WebSite> sites) => _listed.addAll({for (final site in sites) site.host: site.address});

  /// null: not known, or not yet.
  Uint8List? of(String host) {
    if (!_icons.containsKey(host)) {
      _icons[host] = null;
      unawaited(_find(host));
    }
    return _icons[host];
  }

  Future<void> _find(String host) async {
    var icon = await _store.read(host);
    if (icon == null) {
      if (_listed[host] case final address?) {
        icon = await _store.fetch(address);
        if (icon != null) unawaited(_store.write(host, icon));
      }
    }
    if (icon != null) _show(host, icon);
  }

  void _show(String host, Uint8List icon) {
    _icons[host] = icon;
    notifyListeners();
  }

  /// [kept]: also for the next start; not from an incognito tab.
  void seen(String host, Uint8List icon, {required bool kept}) {
    if (_listed.containsKey(host) || !kept) return;
    unawaited(_store.write(host, icon));
    _show(host, icon);
  }
}
