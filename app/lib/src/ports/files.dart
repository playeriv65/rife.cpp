import 'package:cross_file/cross_file.dart';

/// Choosing videos and showing results, as the platform does it.
abstract interface class Files {
  Future<List<XFile>> pick({bool multiple = true});

  /// Opens the folder of [path] with the file selected.
  Future<void> show(String path);
}
