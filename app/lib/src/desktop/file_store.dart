import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/action.dart';
import '../ports/store.dart';
import 'folders.dart';

/// A JSON file.
class FileStore implements Store {
  final File _file;
  FileStore(this._file);

  FileStore.of(Folders folders) : this(File(p.join(folders.settings, 'panel.json')));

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
    // Whole or not at all, also when the program is ended in the middle
    final next = File('${_file.path}.new');
    await next.writeAsString(jsonEncode(values), flush: true);
    for (var tries = 1; ; tries++) {
      try {
        await next.rename(_file.path);
        return;
      } on PathAccessException {
        // Windows refuses while another program reads the file, such as a virus scanner
        if (tries == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }
}
