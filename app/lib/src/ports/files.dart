import 'package:cross_file/cross_file.dart';

enum FileKind { video, sound, subtitles }

/// Choosing videos and showing results, as the platform does it.
abstract interface class Files {
  Future<List<XFile>> pick({bool multiple = true, FileKind kind = FileKind.video});

  /// A folder on this computer; null where a program sees none, or if nothing was chosen.
  Future<String?> pickFolder();

  /// What the player opens [file] by, one that was chosen or dropped.
  String take(XFile file);

  /// Opens the folder of [path] with the file selected; a page saves it among the downloads.
  Future<void> show(String path);

  /// Opens a page of the web in the browser.
  Future<void> browse(Uri page);

  /// [path] is a result that is no longer in the list. Files of the user stay; a page keeps its results only for this list.
  Future<void> release(String path);
}
