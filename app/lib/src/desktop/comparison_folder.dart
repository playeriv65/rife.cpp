import 'dart:io';

import 'package:path/path.dart' as p;

import '../ports/comparison_store.dart';

/// Comparisons as files in a folder for each set.
class ComparisonFolder implements ComparisonStore {
  final Directory _all;
  ComparisonFolder(String folder, {this.room = 240 << 20}) : _all = Directory(folder);

  /// Another window may be writing what has no name yet.
  static const _forgotten = Duration(hours: 1);

  /// Bytes that stay beside a new one, which has up to 60 MB: 300 MB in all.
  final int room;

  /// It can be played while it is written, and the end of mp4 has to be there first.
  static const _end = '.mkv';

  @override
  Future<String?> find(String set, String file) async {
    await Directory(p.join(_all.path, set)).create(recursive: true);
    final wanted = output(set, file);
    final others = <(File, FileStat)>[];
    await for (final entry in _all.list(recursive: true)) {
      final inSet = p.split(p.relative(entry.path, from: _all.path)).first == set;
      final stat = await entry.stat();
      final unfinished = entry is File && p.basenameWithoutExtension(entry.path).endsWith('.part');
      if (!inSet || (unfinished && DateTime.now().difference(stat.modified) > _forgotten)) {
        await _delete(entry);
      } else if (entry is File && !unfinished) {
        others.add((entry, stat));
      }
    }
    if (others.any((one) => p.equals(one.$1.path, wanted))) return wanted;
    others.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var size = 0;
    for (final (entry, stat) in others) {
      if ((size += stat.size) > room) await _delete(entry);
    }
    return null;
  }

  Future<void> _delete(FileSystemEntity entry) async {
    try {
      await entry.delete(recursive: true);
    } on FileSystemException {
      // It plays in another window; the next time
    }
  }

  @override
  String output(String set, String file) => p.join(_all.path, set, '$file$_end');

  /// The name that `rife` gives a file until it is whole.
  @override
  Future<String?> growing(String set, String file) async => p.join(_all.path, set, '$file.part$_end');
}
