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
import 'src/web/picture.dart';
import 'src/web/site.dart';
import 'src/web/web_files.dart';
import 'src/web/web_log.dart';
import 'src/web/web_player.dart';
import 'src/web/web_reports.dart';
import 'src/web/web_rife.dart';
import 'src/web/web_store.dart';
import 'src/web/web_window.dart';

const _demo = 'models-20261223/tears-of-steel.mp4'; // the release of DEMO in kit.yml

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
  final system = window.navigator.userAgent;
  final log = Log(WebLog('rife-kit-log'), endsHidden: true)
    ..start('RIFE Kit $version, $system')
    ..catchErrors();
  final picture = Picture(), files = WebFiles(), film = siteFile(_demo);
  final (demo, _) = await (window.fetch(film.toJS, RequestInit(method: 'HEAD')).toDart, _loadLetters()).wait;
  final preferences = await Preferences.load(const WebStore('rife-kit'));
  return PanelApp(
    browser: true,
    log: log,
    reports: _reports.isEmpty ? null : const WebReports(_reports),
    system: system,
    rife: LoggedRife(WebRife(version), log),
    files: files,
    player: WebPlayer(picture, files),
    window: WebWindow(picture),
    preferences: preferences,
    demo: demo.ok ? film : null,
    // In a tab of its own: a film goes on here
    onDownloads: () => window.open(downloads(preferences.language), '_blank'),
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
