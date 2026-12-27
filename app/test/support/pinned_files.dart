import 'package:cross_file/cross_file.dart';
import 'package:rife_panel/src/ports/files.dart';

/// Chooses the files a test puts in [next] and keeps what was shown.
class PinnedFiles implements Files {
  List<String> next = const [];
  final List<String> shown = [];
  final List<String> released = [];

  @override
  Future<List<XFile>> pick({bool multiple = true, FileKind kind = FileKind.video}) async =>
      next.take(multiple ? next.length : 1).map(XFile.new).toList();

  String? folder;
  @override
  Future<String?> pickFolder() async => folder;

  @override
  String take(XFile file) => file.path;

  @override
  Future<void> show(String path) async => shown.add(path);

  final List<Uri> browsed = [];
  @override
  Future<void> browse(Uri page) async => browsed.add(page);

  @override
  Future<void> release(String path) async => released.add(path);
}
