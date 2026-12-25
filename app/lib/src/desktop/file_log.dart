import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../ports/log_store.dart';
import 'folders.dart';

/// Two files in a folder: the present one, and the one before it. Every text is with the system when [add] returns, so that it outlives a crash.
class FileLog implements LogStore {
  final File _now, _before;

  /// Bytes in a file.
  final int _most;
  RandomAccessFile? _lock;
  @override
  late final bool shared;

  FileLog(String folder, {this._most = 256 << 10})
    : _now = File(p.join(folder, 'rife-kit.log')),
      _before = File(p.join(folder, 'rife-kit.1.log')) {
    var taken = false;
    try {
      Directory(folder).createSync(recursive: true);
      _lock = File(p.join(folder, 'open')).openSync(mode: FileMode.append);
      try {
        _lock!.lockSync(); // the system takes it back when this program ends, however it ends
      } on FileSystemException {
        taken = true;
      }
    } on FileSystemException {
      // Nothing can be kept here, which [add] finds too
    }
    shared = taken;
  }

  FileLog.of(Folders folders) : this(p.join(folders.cache, 'logs'));

  @override
  void add(String text) {
    try {
      _now.writeAsStringSync(text, mode: FileMode.append);
      if (_now.lengthSync() > _most) _now.renameSync(_before.path);
    } on FileSystemException {
      // A full disk is no reason to stop a film
    }
  }

  @override
  String read() => [_before, _now].map(_textOf).join();

  static String _textOf(File file) {
    try {
      return utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return '';
    }
  }

  void close() => _lock?.closeSync();
}
