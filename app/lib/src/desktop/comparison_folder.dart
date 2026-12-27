import 'dart:io';

import 'package:path/path.dart' as p;

import '../ports/comparison_store.dart';

/// Comparisons as files in a folder for each set.
class ComparisonFolder implements ComparisonStore {
  final Directory _all;
  ComparisonFolder(String folder) : _all = Directory(folder);

  /// Another window may be writing what has no name yet.
  static const _forgotten = Duration(hours: 1);

  @override
  Future<String?> find(String set, String file) async {
    await Directory(p.join(_all.path, set)).create(recursive: true);
    await for (final entry in _all.list(recursive: true)) {
      final inSet = p.split(p.relative(entry.path, from: _all.path)).first == set;
      final unfinished = entry is File && p.basenameWithoutExtension(entry.path).endsWith('.part');
      if (inSet && !unfinished) continue;
      try {
        if (!inSet || DateTime.now().difference((await entry.stat()).modified) > _forgotten) {
          await entry.delete(recursive: true);
        }
      } on FileSystemException {
        // It plays in another window; the next time
      }
    }
    final wanted = File(output(set, file));
    return await wanted.exists() ? wanted.path : null;
  }

  @override
  String output(String set, String file) => p.join(_all.path, set, file);
}
