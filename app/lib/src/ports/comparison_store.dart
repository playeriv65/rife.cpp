/// Keeps comparisons in sets that were computed, also when the program has ended.
abstract interface class ComparisonStore {
  /// The names of files are without an ending.
  /// The address of [file] in [set], for the player; null: it is not there. Other sets are deleted, and what was not finished,
  /// and the oldest ones where there would be too much with one more.
  Future<String?> find(String set, String file);

  /// What `video.compare` is told as its output.
  String output(String set, String file);

  /// The address of what `video.compare` has written so far, for the player; null: it plays only when it is whole.
  Future<String?> growing(String set, String file);
}
