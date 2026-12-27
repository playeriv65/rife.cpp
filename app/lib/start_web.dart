import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart';

import 'src/state/log.dart';
import 'src/state/logged_rife.dart';
import 'src/state/preferences.dart';
import 'src/ui/about.dart';
import 'src/ui/app.dart';
import 'src/ui/report.dart';
import 'src/web/picture.dart';
import 'src/web/site.dart';
import 'src/web/web_comparisons.dart';
import 'src/web/web_files.dart';
import 'src/web/web_log.dart';
import 'src/web/web_player.dart';
import 'src/web/web_reports.dart';
import 'src/web/web_rife.dart';
import 'src/web/web_store.dart';
import 'src/web/web_window.dart';

/// The release of DEMO in kit.yml. The second one is for iPhones before the 15 Pro and others that do not decode AV1.
String get _demo {
  final av1 = HTMLVideoElement().canPlayType('video/mp4; codecs="av01.0.08M.08"').isNotEmpty;
  return 'models-20261226/tears-of-steel${av1 ? '' : '-h264'}.mp4';
}

/// The address for reports, given when the page is built (docs/release.md, "Reports"). Without one there are none.
const _reports = String.fromEnvironment('REPORTS');

Future<Widget> start(List<String> arguments) async {
  urlStrategy = null; // the app has no addresses of its own
  await BrowserContextMenu.disableContextMenu(); // the player has one
  LicenseRegistry.addLicense(() async* {
    final file = await window.fetch('engine/mediabunny-LICENSE.txt'.toJS).toDart;
    yield LicenseEntryWithLineBreaks(const [
      'mediabunny',
    ], 'https://github.com/Vanilagy/mediabunny\n\n${(await file.text().toDart).toDart}');
  });
  final page = await WebLog.open(), system = await page.system();
  final log = Log(page, endsHidden: true)
    ..start('RIFE Kit $version, $system')
    ..catchErrors();
  page.cleanWith(log.cleaner.call);
  final asked = StreamController<AskedReport>();
  if (_reports.isNotEmpty) {
    page.onSend((closed) => asked.add((about: 'log', closed: closed)));
    // The popup of the extension opens the page with this in the address
    if (Uri.base.queryParameters.containsKey('report')) asked.add((about: 'video on a page', closed: () {}));
  }
  final picture = Picture(), files = WebFiles(), film = _demo, address = siteFile(film);
  final (demo, _) = await (
    packed ? Future.value(false) : window.fetch(address.toJS, RequestInit(method: 'HEAD')).toDart.then((it) => it.ok),
    _loadLetters(),
  ).wait;
  const name = 'rife-kit';
  final Preferences preferences;
  if (packed) {
    final store = ExtensionStore(name);
    preferences = await Preferences.load(store, changes: store.changes); // the panel in other pages has the same choice
  } else {
    preferences = await Preferences.load(const WebStore(name));
  }
  return PanelApp(
    browser: true,
    extension: packed,
    log: log,
    reports: _reports.isEmpty ? null : const WebReports(_reports),
    videosOfPages: packed ? videosOfPages : null,
    reportAsked: asked.stream,
    platform: packed ? 'extension' : 'web',
    system: system,
    rife: LoggedRife(WebRife(version), log),
    files: files,
    player: WebPlayer(picture, files),
    window: WebWindow(picture),
    preferences: preferences,
    demo: demo ? (address: address, version: film.replaceAll('/', ' ')) : null,
    comparisons: const WebComparisons(),
    // In a tab of its own: a film goes on here
    onDownloads: () => window.open(downloads(preferences.language), '_blank'),
    onEverywhere: packed ? showEverywhere : null,
  );
}

/// The fonts of tool/build_web.sh: the letters of the texts that Roboto lacks, under a name of [panelTheme], else the first text would show boxes until Flutter has found
/// a font; and the weights of Roboto.
Future<void> _loadLetters() => [
  _load('Noto Sans CJK SC', const ['texts']),
  _load('Roboto', const ['Roboto-Medium', 'Roboto-Bold']),
].wait;

Future<void> _load(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final file in files) {
    final font = await window.fetch('fonts/$file.woff2'.toJS).toDart;
    if (font.ok) loader.addFont(font.arrayBuffer().toDart.then((bytes) => ByteData.view(bytes.toDart)));
  }
  await loader.load();
}
