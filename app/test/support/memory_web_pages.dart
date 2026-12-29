import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:rife_panel/src/model/web_page.dart';
import 'package:rife_panel/src/model/web_site.dart';
import 'package:rife_panel/src/ports/web_pages.dart';
import 'package:rife_panel/src/state/browsing.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/state/site_icons.dart';
import 'package:rife_panel/src/state/speed_test.dart';
import 'package:rife_panel/src/state/web_library.dart';

import 'memory_player.dart';
import 'memory_rife.dart';

/// With the networks and the speed test of a program that is not there.
Browsing memoryBrowsing(BrowserParts parts, Preferences preferences, [MemoryRife? rife]) {
  final program = rife ?? MemoryRife();
  final models = Models(program, preferences, () {});
  return Browsing(parts, preferences, models, SpeedTest(program, preferences, models));
}

/// A browser without a WebView, network or files.
Future<BrowserParts> memoryBrowser(MemoryWebPages pages, {MemoryStore? store}) async => (
  pages: pages,
  library: await WebLibrary.load(store ?? MemoryStore()),
  icons: SiteIcons(MemoryIcons()),
  suggestions: MemorySuggestions(),
);

class MemorySuggestions implements Suggestions {
  final asked = <String>[];
  @override
  Future<List<String>> of(String text) async {
    asked.add(text);
    return ['$text software', '$text online'];
  }
}

class MemoryIcons implements IconStore {
  final kept = <String>[];
  @override
  Future<Uint8List?> read(String host) async => null;
  @override
  Future<void> write(String host, Uint8List icon) async => kept.add(host);
  @override
  Future<Uint8List?> fetch(String address) async => null;
}

/// Pages without a WebView; [calls] are what was asked of it.
class MemoryWebPages implements WebPages {
  final calls = <String>[];
  final icon = StreamController<String>.broadcast(), told = StreamController<(int, WebPageState?)>.broadcast();
  final signs = StreamController<(int, Uint8List)>.broadcast();
  final links = StreamController<String>.broadcast(), offered = StreamController<WebFile>.broadcast();
  final gone = StreamController<int>.broadcast();
  late bool Function(int tab, String host) starts;
  late int Function(int opener) opens;

  /// In the place of the sites of the package.
  List<WebSite>? list;
  int? shown;
  bool covered = false;

  /// Of the tab that is shown.
  void say(
    String address, {
    int? tab,
    String title = '',
    double progress = 1,
    bool back = false,
    bool makes = false,
    bool full = false,
    String? problem,
  }) => told.add((
    tab ?? shown!,
    (
      address: address,
      title: title,
      progress: progress,
      back: back,
      forward: false,
      makes: makes,
      full: full,
      problem: problem,
    ),
  ));

  Future<void> end() => [icon.close(), told.close(), signs.close(), links.close(), offered.close(), gone.close()].wait;

  @override
  Future<List<WebSite>> get sites async =>
      list ?? WebSite.listFrom(File('../web/webview/sites/sites.json').readAsStringSync());
  @override
  Future<String?> get opened async => null;
  @override
  Stream<String> get asked => icon.stream;
  @override
  Future<bool> get keepsApart async => true;
  @override
  Stream<(int, WebPageState?)> get states => told.stream;
  @override
  Stream<(int, Uint8List)> get icons => signs.stream;
  @override
  Stream<String> get pressed => links.stream;
  @override
  Stream<WebFile> get files => offered.stream;
  @override
  Stream<int> get closed => gone.stream;
  @override
  set startsOn(bool Function(int tab, String host) value) => starts = value;
  @override
  set onWindow(int Function(int opener) value) => opens = value;
  @override
  Future<void> open(int tab, String address, {required bool desktop, required bool incognito}) async =>
      calls.add('open $tab $address${desktop ? ', desktop' : ''}${incognito ? ', incognito' : ''}');
  @override
  Future<void> show(int? tab) async => shown = tab;
  @override
  Future<void> drop(int tab) async => calls.add('drop $tab');
  @override
  Future<void> forget() async => calls.add('forget');
  @override
  Future<void> back() async => calls.add('back');
  @override
  Future<void> forward() async => calls.add('forward');
  @override
  Future<void> reload() async => calls.add('reload');
  @override
  Future<void> leaveFull() async => calls.add('leaveFull');
  @override
  Future<void> setFrames(bool on) async => calls.add('frames $on');
  @override
  Future<Uint8List?> get picture async => null;
  Rect? placed;
  @override
  Future<void> place(Rect place) async => placed = place;
  @override
  Future<void> cover(bool on) async => covered = on;
  Map<String, Object?>? settings;
  @override
  Future<void> setSettings(Map<String, Object?> all) async => settings = all;
  FilmChoice? films;
  @override
  Future<void> setFilms(FilmChoice? choice) async => films = choice;
  @override
  Future<void> pin(String name, String address, Uint8List? icon) async => calls.add('pin $name $address');
  @override
  Future<int?> download(WebFile file) async {
    calls.add('download ${file.name}');
    return file.address.startsWith('https') ? 7 : null;
  }

  @override
  Future<List<DownloadState>> downloads(List<int> ids) async => [
    for (final _ in ids) (bytes: 3000000, whole: 12000000, phase: DownloadPhase.running),
  ];
  @override
  Future<bool> openDownload(int id) async => true;
  @override
  Future<void> cancelDownload(int id) async => calls.add('cancel $id');
  @override
  Future<void> close() async => calls.add('close');
}
