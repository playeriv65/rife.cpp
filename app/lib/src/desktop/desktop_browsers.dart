import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../model/found_browser.dart';
import '../ports/browsers.dart';
import 'folders.dart';

/// Browsers of Windows. The extension comes in the folder `extension` beside this program, without the model, which `rife` has too.
class DesktopBrowsers implements Browsers {
  final Folders _folders;

  /// Where the program with this file name is installed.
  final String? Function(String program) installed;
  DesktopBrowsers(this._folders, {this.installed = _appPath});

  String get _brought => p.join(_folders.program, 'extension');

  @override
  String get folder => p.join(_folders.settings, 'extension');

  @override
  Future<List<FoundBrowser>> find() async => [
    if (File(p.join(_brought, 'manifest.json')).existsSync())
      for (final kind in BrowserKind.values)
        if (installed(kind.program) case final program?) FoundBrowser(kind, program),
  ];

  /// What belongs into [folder], by its name there.
  Future<Map<String, File>> _files() async {
    final models = jsonDecode(await File(p.join(_brought, 'files', 'models.json')).readAsString()) as Map;
    final model = ((models['models'] as List).single as Map)['id']! as String;
    final named = RegExp('^${RegExp.escape(model)}(-\\d{8})?\\.gguf\$'); // with the day of its weights
    return {
      await for (final file in Directory(_brought).list(recursive: true))
        if (file is File) p.relative(file.path, from: _brought): file,
      await for (final file in Directory(p.join(_folders.program, 'tools', 'models')).list())
        if (file is File && named.hasMatch(p.basename(file.path))) p.join('files', 'model.gguf'): file,
    };
  }

  static Future<bool> _same(File a, File b) async =>
      await b.exists() &&
      await a.length() == await b.length() &&
      listEquals(await a.readAsBytes(), await b.readAsBytes());

  @override
  Future<Placed> placed() async {
    if (!File(p.join(folder, 'manifest.json')).existsSync()) return Placed.nowhere;
    for (final MapEntry(key: name, value: file) in (await _files()).entries) {
      if (!await _same(file, File(p.join(folder, name)))) return Placed.old;
    }
    return Placed.current;
  }

  @override
  Future<void> place() async {
    for (final MapEntry(key: name, value: file) in (await _files()).entries) {
      final to = File(p.join(folder, name));
      if (await _same(file, to)) continue;
      await to.parent.create(recursive: true);
      await file.copy(to.path);
    }
  }

  /// The extension finds `kit.json` beside it when a browser has loaded it, and sends the word in it to the port in it (web/extension/background.js).
  @override
  Future<Future<void> Function()> listen(void Function(BrowserKind) heard) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final random = Random.secure();
    final word = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    server.listen((request) {
      final right = request.method == 'POST' && request.uri.path == '/$word';
      if (right) {
        final edge = request.headers.value(HttpHeaders.userAgentHeader)?.contains('Edg/') ?? false;
        heard(edge ? BrowserKind.edge : BrowserKind.chrome);
      }
      request.response
        ..statusCode = right ? HttpStatus.ok : HttpStatus.notFound
        ..close();
    });
    final file = File(p.join(folder, 'kit.json'));
    await file.writeAsString(jsonEncode({'port': server.port, 'word': word}));
    return () async {
      await server.close(force: true);
      if (file.existsSync()) await file.delete();
    };
  }

  @override
  Future<void> open(FoundBrowser browser, [String? page]) =>
      Process.start(browser.program, ['--new-window', ?page], mode: ProcessStartMode.detached);
}

/// Where Windows finds [program] when somebody starts it by its name: https://learn.microsoft.com/windows/win32/shell/app-registration
String? _appPath(String program) {
  const users = 0x80000001, computers = 0x80000002; // HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE
  for (final root in const [users, computers]) {
    if (_registered(root, 'Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\$program') case final path?) {
      final file = path.replaceAll('"', '');
      if (File(file).existsSync()) return file;
    }
  }
  return null;
}

final _getValue = DynamicLibrary.open('advapi32.dll')
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Void>, Pointer<Utf16>, Pointer<Uint32>),
      int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Void>, Pointer<Utf16>, Pointer<Uint32>)
    >('RegGetValueW');

/// The text that [key] itself has; null if there is none.
String? _registered(int root, String key) => using((memory) {
  const text = 0x02 | 0x04; // RRF_RT_REG_SZ, RRF_RT_REG_EXPAND_SZ, which it expands
  const characters = 1024;
  final value = memory<Uint16>(characters).cast<Utf16>();
  final size = memory<Uint32>()..value = 2 * characters;
  // The keys of the system begin with 0x80000000 as a number with a sign
  final failed = _getValue(
    root.toSigned(32),
    key.toNativeUtf16(allocator: memory),
    nullptr,
    text,
    nullptr,
    value,
    size,
  );
  return failed == 0 ? value.toDartString() : null;
});
