/// Keeps comparisons that were computed, also when the program has ended.
abstract interface class ComparisonStore {
  /// The address of [file] in [set], for the player; null: it is not there. Other sets are deleted, and what was not finished.
  Future<String?> find(String set, String file);

  /// What `video.compare` is told as its output.
  String output(String set, String file);
}
