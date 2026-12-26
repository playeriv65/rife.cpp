import 'dart:io';

import 'package:path/path.dart' as p;

/// What new frames take of the GPU, told to the other windows of this program: each has a process of its own.
class SharedWork {
  static const _ending = '.busy';

  /// Another window has ended without a word, or shows no new frames.
  static const _old = Duration(seconds: 4);

  final String _folder;
  final File _own;
  bool _works = false;
  SharedWork(this._folder, String name) : _own = File(p.join(_folder, '$name$_ending'));

  /// The share of its time, once a second.
  void tell(double busy) {
    if (busy > 0) {
      _own.writeAsStringSync(busy.toStringAsFixed(3));
    } else if (_works) {
      _own.deleteSync();
    }
    _works = busy > 0;
  }

  Future<double> others() async {
    var all = 0.0;
    await for (final file in Directory(_folder).list()) {
      if (file is! File || !file.path.endsWith(_ending) || p.equals(file.path, _own.path)) continue;
      try {
        if (DateTime.now().difference(await file.lastModified()) > _old) continue;
        all += double.tryParse(await file.readAsString()) ?? 0;
      } on FileSystemException {
        continue; // it has just ended
      }
    }
    return all;
  }

  void dispose() => tell(0);
}
