import 'dart:js_interop';

import '../ports/comparison_store.dart';
import 'engine.dart';

/// Comparisons among the browser's own files (web/src/tools.ts).
class WebComparisons implements ComparisonStore {
  const WebComparisons();

  @override
  Future<String?> find(String set, String file) async => switch (await (await engine).compared(set, file).toDart) {
    final found? => named(found.toDart, file),
    null => null,
  };

  @override
  String output(String set, String file) => '$set/$file';

  /// As the player takes files: the name goes with the address.
  static String named(String address, String file) => '$address#${Uri.encodeComponent(file)}';
}
