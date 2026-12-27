import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import '../ports/files.dart';

class DesktopFiles implements Files {
  static const _extensions = {
    FileKind.video: ['mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi', 'ts', 'm2ts', 'wmv', 'flv'],
    FileKind.sound: ['mka', 'm4a', 'aac', 'mp3', 'flac', 'opus', 'ogg', 'ac3', 'eac3', 'dts', 'wav'],
    FileKind.subtitles: ['srt', 'ass', 'ssa', 'vtt', 'sub', 'sup', 'idx'],
  };

  @override
  Future<List<XFile>> pick({bool multiple = true, FileKind kind = FileKind.video}) async {
    final types = [XTypeGroup(extensions: _extensions[kind])];
    return multiple ? openFiles(acceptedTypeGroups: types) : [?await openFile(acceptedTypeGroups: types)];
  }

  @override
  Future<String?> pickFolder() => getDirectoryPath();

  @override
  String take(XFile file) => file.path;

  @override
  Future<void> show(String path) async {
    path = p.normalize(path); // Explorer takes no slashes, which a list of mpv can have
    if (Platform.isWindows) {
      await Process.start('explorer.exe', ['/select,', path]);
    } else if (Platform.isMacOS) {
      await Process.start('open', ['-R', path]);
    } else {
      await Process.start('xdg-open', [p.dirname(path)]);
    }
  }

  @override
  Future<void> browse(Uri page) => Platform.isWindows
      ? Process.start('rundll32.exe', ['url.dll,FileProtocolHandler', '$page'])
      : Process.start(Platform.isMacOS ? 'open' : 'xdg-open', ['$page']);

  @override
  Future<void> release(String path) async {}
}
