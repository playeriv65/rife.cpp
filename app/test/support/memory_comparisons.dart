import 'package:rife_panel/src/ports/comparison_store.dart';

/// Comparisons without files: those of [there], as `set/file`.
class MemoryComparisons implements ComparisonStore {
  final Set<String> there = {};

  @override
  Future<String?> find(String set, String file) async {
    there.removeWhere((one) => !one.startsWith('$set/'));
    return there.contains('$set/$file') ? '$set/$file' : null;
  }

  @override
  String output(String set, String file) => '$set/$file';

  /// Whether a file can be played while it is written.
  bool shows = true;
  @override
  Future<String?> growing(String set, String file) async => shows ? '$set/$file.part' : null;
}
