import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../desktop/folders.dart';

/// The licenses of the programs and libraries of others in the APK, for the list that Flutter shows of its own packages. Their files are called
/// `<name>-<file>.txt`.
Stream<LicenseEntry> licensesOf(Folders folders) async* {
  final files = Directory(p.join(folders.program, 'licenses')).listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    yield LicenseEntryWithLineBreaks([p.basename(file.path).split('-').first], await file.readAsString());
  }
}
