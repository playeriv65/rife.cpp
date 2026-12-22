import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import '../ports/files.dart';

class DesktopFiles implements Files {
  static const _videos = [
    XTypeGroup(extensions: ['mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi', 'ts', 'm2ts', 'wmv', 'flv']),
  ];

  @override
  Future<List<XFile>> pick({bool multiple = true}) async =>
      multiple ? openFiles(acceptedTypeGroups: _videos) : [?await openFile(acceptedTypeGroups: _videos)];

  @override
  Future<void> show(String path) async {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', ['/select,', path]);
    } else {
      await Process.start('xdg-open', [p.dirname(path)]);
    }
  }
}
