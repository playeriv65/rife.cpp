import 'package:cross_file/cross_file.dart';

enum FileKind { video, sound, subtitles }

/// Choosing videos and showing results, as the platform does it.
abstract interface class Files {
  Future<List<XFile>> pick({bool multiple = true, FileKind kind = FileKind.video});

  /// Opens the folder of [path] with the file selected.
  Future<void> show(String path);
}
