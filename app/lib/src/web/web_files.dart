import 'dart:js_interop';

import 'package:file_selector/file_selector.dart';
import 'package:web/web.dart' show window;

import '../ports/files.dart';
import 'engine.dart';

/// Files that the user gives to the page, by the browser's dialog or by dropping them. A page finds no other files of a folder, so what it was given is its list.
class WebFiles implements Files {
  /// The videos, as the player opens them.
  final List<String> videos = [];

  static const _types = {
    FileKind.video: XTypeGroup(webWildCards: ['video/*'], extensions: ['mkv', 'mp4', 'm4v', 'mov', 'webm']),
    FileKind.sound: XTypeGroup(webWildCards: ['audio/*']),
    FileKind.subtitles: XTypeGroup(extensions: subtitles),
  };
  static const subtitles = ['srt', 'vtt', 'ass', 'ssa'];

  @override
  Future<List<XFile>> pick({bool multiple = true, FileKind kind = FileKind.video}) async {
    final files = await openFiles(acceptedTypeGroups: [_types[kind]!]);
    files.forEach(take); // several videos make a list also where only the first one is opened
    return multiple ? files : files.take(1).toList();
  }

  @override
  Future<String?> pickFolder() async => null;

  /// `blob:<number>#<name>`: the browser finds the file by the number, and its name goes with it.
  @override
  String take(XFile file) {
    final name = '#${Uri.encodeComponent(file.name)}';
    final address = '${file.path}$name';
    if (subtitles.any(file.name.toLowerCase().endsWith)) return address;
    // The same file chosen again has another number
    final known = videos.indexWhere((video) => video.endsWith(name));
    known < 0 ? videos.add(address) : videos[known] = address;
    return address;
  }

  @override
  Future<void> show(String path) async {
    final [output, name] = path.split('#');
    (await engine).save(output, Uri.decodeComponent(name));
  }

  @override
  Future<void> browse(Uri page) async => window.open('$page', '_blank');

  @override
  Future<void> release(String path) async => (await engine).release(path.split('#').first).toDart;
}
