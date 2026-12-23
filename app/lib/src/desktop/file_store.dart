import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/action.dart';
import '../ports/store.dart';

/// A JSON file in the user's folder for settings.
class FileStore implements Store {
  final File _file;
  FileStore(this._file);

  factory FileStore.find() {
    final environment = Platform.environment;
    final folder = Platform.isWindows
        ? environment['APPDATA']!
        : environment['XDG_CONFIG_HOME'] ?? p.join(environment['HOME']!, '.config');
    return FileStore(File(p.join(folder, 'rife.cpp', 'panel.json')));
  }

  @override
  Future<Json> read() async {
    try {
      return jsonDecode(await _file.readAsString()) as Json;
    } on PathNotFoundException {
      return {}; // the first start
    } on FormatException {
      return {}; // damaged, for example by a full disk: nothing in it is worth more than a speed test
    }
  }

  @override
  Future<void> write(Json values) async {
    await _file.parent.create(recursive: true);
    await _file.writeAsString(jsonEncode(values), flush: true);
  }
}
