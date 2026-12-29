import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/action.dart';
import '../model/smoothing.dart';
import '../model/web_page.dart';
import '../model/web_site.dart';
import '../ports/web_pages.dart';
import 'models.dart';
import 'preferences.dart';
import 'site_icons.dart';
import 'speed_test.dart';
import 'web_library.dart';

/// What the browser is made of.
typedef BrowserParts = ({WebPages pages, WebLibrary library, SiteIcons icons, Suggestions suggestions});

class BrowserTab {
  final int id;

  /// Leaves nothing behind.
  final bool incognito;
  BrowserTab._(this.id, this.incognito);

  /// What was asked for; null: the first page of the browser.
  String? _asked;
  String _title = '';
  WebPageState? page;

  /// How it looked when it was left.
  Uint8List? picture;
  Uint8List? _icon;

  /// There is a WebView for it.
  bool _open = false;
  (String, String)? _visited;

  String? get address => page?.address.isNotEmpty ?? false ? page!.address : _asked;
  String get title => page?.title.isNotEmpty ?? false ? page!.title : _title;
}

/// The browser: its tabs, and what the user wants of each site.
class Browsing extends ChangeNotifier {
  final BrowserParts _parts;
  final Preferences _preferences;
  final Models _models;
  final SpeedTest _speedTest;
  final _listening = <StreamSubscription<void>>[];
  WebPages get pages => _parts.pages;
  WebLibrary get library => _parts.library;
  SiteIcons get icons => _parts.icons;
  Suggestions get suggestions => _parts.suggestions;

  Browsing(this._parts, this._preferences, this._models, this._speedTest) {
    pages
      ..startsOn = ((tab, host) => framesOn(host, incognito: _find(tab)?.incognito ?? false))
      ..onWindow = _window;
    _listening.addAll([
      pages.states.listen((said) => _said(said.$1, said.$2)),
      pages.icons.listen((said) {
        final tab = _find(said.$1), address = tab?.address;
        if (address == null) return;
        tab!._icon = said.$2;
        icons.seen(hostOf(address), said.$2, kept: !tab.incognito);
        notifyListeners();
      }),
      pages.closed.listen((id) {
        if (_find(id) case final tab?) remove(tab);
      }),
    ]);
    _preferences.addListener(_tell);
    _tell();
    _choosing.addListener(_tellFilms);
    _tellFilms();
    for (final page in library.tabs) {
      tabs.add(
        _make()
          .._asked = page.address
          .._title = page.title,
      );
    }
    if (tabs.isEmpty) tabs.add(_make());
    _tab = tabs[library.tab.clamp(0, tabs.length - 1)];
    unawaited(pages.keepsApart.then((can) => _change(() => offersIncognito = can)));
    unawaited(
      pages.sites.then((all) {
        icons.list(all);
        _ready = true;
        _change(() => sites = all);
        _wake();
      }),
    );
  }

  /// More pages than these do not stay in memory; an older one is loaded again when its tab is chosen.
  static const _most = 4;

  /// What the engine in a page reads of the settings (web/src/choice.ts). Presets that were found for the engine of the films do not hold for that of the pages, which times itself with the first video.
  static const _shared = ['level', 'language', 'monitor'];

  /// By host: `false`, no new frames; `true`, the page for computers.
  static const _framesKey = 'web_frames', _desktopKey = 'web_desktop';

  List<WebSite> sites = const [];
  bool offersIncognito = false;
  final tabs = <BrowserTab>[];
  late BrowserTab _tab;
  int _last = 0;
  bool _gone = false;

  /// The sites are known, and with them which page of one to ask for.
  bool _ready = false;

  /// Those with a WebView, the one that was seen last at the end.
  final _open = <BrowserTab>[];

  /// What was chosen for sites in incognito tabs.
  final _apart = <String, Json>{};

  BrowserTab get tab => _tab;
  WebPageState? get page => _tab.page;

  /// Of the page that is open or on its way; null: the first page of the browser.
  String? get address => _tab.address;

  void _change(void Function() what) {
    if (_gone) return;
    what();
    notifyListeners();
  }

  BrowserTab _make({bool incognito = false}) => BrowserTab._(++_last, incognito);
  BrowserTab? _find(int id) => tabs.where((tab) => tab.id == id).firstOrNull;

  void _said(int id, WebPageState? state) {
    final tab = _find(id);
    if (tab == null) return;
    tab.page = state;
    if (state == null) {
      _open.remove(tab);
      tab._open = false;
      if (tab == _tab) {
        tab._asked = null;
        tab._title = '';
        unawaited(pages.show(null));
      }
    } else if (state.address.isNotEmpty) {
      tab._asked = state.address;
      if (state.title.isNotEmpty) tab._title = state.title;
      final seen = (state.address, state.title);
      if (!tab.incognito && state.progress == 1 && state.problem != 'certificate' && seen != tab._visited) {
        tab._visited = seen;
        library.visited(state.address, state.title);
        _keepTabs();
      }
    }
    notifyListeners();
  }

  int _window(int opener) {
    final from = _find(opener);
    final tab = _make(incognito: from?.incognito ?? false).._open = true;
    tabs.insert(from == null ? tabs.length : tabs.indexOf(from) + 1, tab);
    _tab = tab;
    _used(tab);
    notifyListeners();
    return tab.id;
  }

  void _used(BrowserTab tab) {
    _open
      ..remove(tab)
      ..add(tab);
    while (_open.length > _most) {
      final old = _open.removeAt(0).._open = false;
      old.page = null;
      unawaited(pages.drop(old.id));
    }
  }

  /// Shows the page of the tab, and loads it where it is not there. The calls keep their order, also when another tab is chosen at once.
  void _wake() {
    if (!_ready || _gone) return;
    final BrowserTab(:id, :address, :incognito) = _tab;
    if (address == null) {
      unawaited(pages.show(null));
      return;
    }
    if (!_tab._open) {
      _tab._open = true;
      final desktop = desktopOn(hostOf(address), incognito: incognito);
      unawaited(pages.open(id, address, desktop: desktop, incognito: incognito));
    }
    _used(_tab);
    unawaited(pages.show(id));
  }

  void _keepTabs() {
    final kept = [
      for (final tab in tabs)
        if (!tab.incognito && tab.address != null) tab,
    ];
    final now = DateTime.now();
    library.keepTabs([
      for (final tab in kept) WebPage(tab.address!, tab.title, now),
    ], kept.indexOf(_tab).clamp(0, kept.length));
  }

  /// In this tab.
  void open(String address) {
    _tab
      .._asked = address
      .._title = ''
      ..page = null
      .._icon = null
      .._open = false;
    notifyListeners();
    _wake();
    _keepTabs();
  }

  /// To the first page of the browser, in this tab.
  void home() {
    if (_tab._open) unawaited(pages.drop(_tab.id));
    _open.remove(_tab);
    _tab
      .._asked = _tab.page = _tab.picture = _tab._icon = null
      .._title = ''
      .._open = false;
    notifyListeners();
    unawaited(pages.show(null));
    _keepTabs();
  }

  /// A new one; without [address] with the first page of the browser.
  void add({String? address, bool incognito = false}) {
    // An empty one does as well
    final empty = tabs.where((tab) => tab.address == null && tab.incognito == incognito).firstOrNull;
    if (empty == null) tabs.add(_make(incognito: incognito));
    _tab = empty ?? tabs.last;
    address == null ? select(_tab) : open(address);
  }

  void select(BrowserTab tab) {
    _tab = tab;
    notifyListeners();
    _wake();
    _keepTabs();
  }

  void remove(BrowserTab tab) {
    final at = tabs.indexOf(tab);
    tabs.removeAt(at);
    _open.remove(tab);
    if (tab._open) unawaited(pages.drop(tab.id));
    if (tab.incognito && !tabs.any((tab) => tab.incognito)) {
      _apart.clear();
      unawaited(pages.forget());
    }
    if (tabs.isEmpty) tabs.add(_make());
    select(tab == _tab ? tabs[(at - 1).clamp(0, tabs.length - 1)] : _tab);
  }

  /// From an icon on the home screen: the tab that has the page already, or a new one.
  void show(String address) {
    final there = tabs.where((tab) => !tab.incognito && tab.address == address).firstOrNull;
    there == null ? add(address: address) : select(there);
  }

  /// Before something hides the page that shows how it looks.
  Future<void> remember() async {
    final tab = _tab;
    if (tab.address == null) return;
    final picture = await pages.picture;
    _change(() => tab.picture = picture ?? tab.picture);
  }

  Uint8List? iconOf(BrowserTab tab) => switch (tab.address) {
    null => null,
    final address => tab.incognito ? tab._icon : icons.of(hostOf(address)),
  };

  late final _choosing = Listenable.merge([_preferences, _models, _speedTest]);

  /// The presets of the films hold for those of pages too, where the same player shows them.
  FilmChoice? get _films {
    final model = _models.current?.file;
    if (model == null || _speedTest.wrong != null) return null;
    final chosen = _preferences['level'];
    final preset = Preset.of(chosen) ?? Preset.balanced;
    return (
      model: model,
      levels: switch (chosen) {
        final String level when level.contains('/') => [(lines: 0, level: level)],
        _ when _speedTest.sizes.isEmpty => [(lines: 0, level: preset.name)],
        _ => [for (final size in _speedTest.sizes) (lines: size.lines, level: 'max-${size.of(preset)}')],
      },
    );
  }

  String? _toldFilms;
  void _tellFilms() {
    final films = _films;
    if ('$films' == _toldFilms) return;
    _toldFilms = '$films';
    unawaited(pages.setFilms(films));
  }

  void _tell() => unawaited(pages.setSettings({for (final name in _shared) name: ?_preferences[name]}));

  bool _choice(String key, String host, bool otherwise, bool incognito) {
    final site = hostOf('https://$host');
    final apart = incognito ? _apart[key] : null;
    return (apart?[site] ?? (_preferences[key] as Json?)?[site] ?? otherwise) as bool;
  }

  String get _host => hostOf(address!);
  void _choose(String key, bool on) {
    if (_tab.incognito) {
      (_apart[key] ??= {})[_host] = on;
    } else {
      _preferences[key] = {...?_preferences[key] as Json?, _host: on};
    }
  }

  bool framesOn(String host, {required bool incognito}) => _choice(_framesKey, host, true, incognito);
  bool get frames => framesOn(_host, incognito: _tab.incognito);
  set frames(bool on) {
    _choose(_framesKey, on);
    unawaited(pages.setFrames(on));
    notifyListeners();
  }

  bool desktopOn(String host, {required bool incognito}) => _choice(
    _desktopKey,
    host,
    sites.any((site) => site.desktop && (host == site.host || host.endsWith('.${site.host}'))),
    incognito,
  );
  bool get desktop => desktopOn(_host, incognito: _tab.incognito);

  /// Loads the page anew.
  set desktop(bool on) {
    _choose(_desktopKey, on);
    open(address!);
  }

  /// The name under which the page is put on the home screen.
  void pin(String language) {
    final host = _host;
    final site = sites.where((site) => site.host == host).firstOrNull;
    unawaited(pages.pin(site?.nameIn(language) ?? host, address!, icons.of(host)));
  }

  /// The performance monitor over the videos of all pages, as in the extension.
  bool get monitor => _preferences['monitor'] == true;
  set monitor(bool on) => _preferences['monitor'] = on;

  bool get bookmarked => library.isBookmark(address!);
  set bookmarked(bool on) {
    library.setBookmark(address!, _tab.title, on: on);
    notifyListeners();
  }

  /// false: it cannot be loaded.
  Future<bool> download(WebFile file) async {
    final id = await pages.download(file);
    if (id != null && !(_find(file.tab)?.incognito ?? false)) library.downloaded(id, file.name, file.address);
    return id != null;
  }

  @override
  void dispose() {
    _gone = true;
    _preferences.removeListener(_tell);
    _choosing.removeListener(_tellFilms);
    for (final one in _listening) {
      unawaited(one.cancel());
    }
    unawaited(pages.close());
    super.dispose();
  }
}
