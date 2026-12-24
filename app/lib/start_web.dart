import 'dart:js_interop';
import 'dart:ui_web';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart';

import 'src/state/preferences.dart';
import 'src/ui/about.dart';
import 'src/ui/app.dart';
import 'src/web/picture.dart';
import 'src/web/web_files.dart';
import 'src/web/web_player.dart';
import 'src/web/web_rife.dart';
import 'src/web/web_store.dart';
import 'src/web/web_window.dart';

const _demo = 'demo/tears-of-steel.mp4';

Future<Widget> start(List<String> arguments) async {
  urlStrategy = null; // the app has no addresses of its own
  await BrowserContextMenu.disableContextMenu(); // the player has one
  final picture = Picture(), files = WebFiles();
  final (demo, _) = await (window.fetch(_demo.toJS, RequestInit(method: 'HEAD')).toDart, _loadLetters()).wait;
  return PanelApp(
    browser: true,
    rife: WebRife(version),
    files: files,
    player: WebPlayer(picture, files),
    window: WebWindow(picture),
    preferences: await Preferences.load(const WebStore('rife-kit')),
    demo: demo.ok ? _demo : null,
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
