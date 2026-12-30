import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/desktop_browsers.dart';
import 'package:rife_panel/src/desktop/folders.dart';
import 'package:rife_panel/src/model/found_browser.dart';
import 'package:rife_panel/src/ports/browsers.dart';

void main() {
  late Directory folder;
  late DesktopBrowsers browsers;
  File brought(String name) => File(p.join(folder.path, 'program', name));
  File placed(String name) => File(p.join(browsers.folder, name));
  void write(File file, String text) => file
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('rife-kit-browsers');
    addTearDown(() => folder.deleteSync(recursive: true));
    browsers = DesktopBrowsers(
      Folders(program: p.join(folder.path, 'program'), settings: p.join(folder.path, 'user'), cache: folder.path),
      installed: (program) => program == 'chrome.exe' ? r'C:\Chrome\chrome.exe' : null,
    );
    write(brought('extension/manifest.json'), '{"version": "1"}');
    write(brought('extension/engine/plan.wasm'), 'plan');
    write(brought('extension/files/models.json'), '{"models": [{"id": "rife-small"}]}');
    write(brought('tools/models/rife-small-20261223.gguf'), 'model');
  });

  test('the browsers that are installed', () async {
    final found = await browsers.find();
    expect([for (final one in found) (one.kind, one.program)], [(BrowserKind.chrome, r'C:\Chrome\chrome.exe')]);
  });

  test('Windows knows where Edge is', testOn: 'windows', () async {
    final all = await DesktopBrowsers(
      Folders(program: p.join(folder.path, 'program'), settings: folder.path, cache: folder.path),
    ).find();
    final edge = all.singleWhere((one) => one.kind == BrowserKind.edge);
    expect(File(edge.program).existsSync(), isTrue);
  });

  test('without the files of the extension there is nothing to install', () async {
    brought('extension/manifest.json').deleteSync();
    expect(await browsers.find(), isEmpty);
  });

  test('the extension gets a place that stays, with the model that the program has', () async {
    expect(await browsers.placed(), Placed.nowhere);
    await browsers.place();
    expect(await browsers.placed(), Placed.current);
    expect(placed('engine/plan.wasm').readAsStringSync(), 'plan');
    expect(placed('files/model.gguf').readAsStringSync(), 'model');
  });

  test('a newer program has a newer extension', () async {
    await browsers.place();
    write(placed('_metadata/of the browser'), 'x');
    write(brought('extension/engine/plan.wasm'), 'PLAN'); // as long as before
    expect(await browsers.placed(), Placed.old);
    await browsers.place();
    expect(await browsers.placed(), Placed.current);
    expect(placed('_metadata/of the browser').existsSync(), isTrue);
  });

  test('hears of the browser that has loaded it, and of nobody else', () async {
    await browsers.place();
    final heard = <BrowserKind>[];
    final close = await browsers.listen(heard.add);
    final {'port': int port, 'word': String word} = jsonDecode(placed('kit.json').readAsStringSync()) as Map;
    final client = HttpClient();
    Future<int> tell(String word, String browser, {String method = 'POST'}) async {
      final request = await client.open(method, '127.0.0.1', port, word);
      request.headers.set('user-agent', browser);
      return (await (await request.close()).drain(0).then((_) => request.done)).statusCode;
    }

    expect(await tell('wrong', 'Chrome/159.0.0.0'), 404);
    expect(await tell(word, 'Chrome/159.0.0.0', method: 'GET'), 404);
    expect(heard, isEmpty);
    expect(await tell(word, 'Chrome/159.0.0.0 Safari/537.36 Edg/159.0.0.0'), 200);
    expect(await tell(word, 'Chrome/159.0.0.0 Safari/537.36'), 200);
    expect(heard, [BrowserKind.edge, BrowserKind.chrome]);
    client.close();
    await close();
    expect(placed('kit.json').existsSync(), isFalse);
    expect(await browsers.placed(), Placed.current);
  });
}
