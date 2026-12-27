import 'dart:js_interop';

import '../ports/comparison_store.dart';
import 'engine.dart';

/// Comparisons among the browser's own files (web/src/tools.ts).
class WebComparisons implements ComparisonStore {
  const WebComparisons();

  @override
  Future<String?> find(String set, String file) async =>
      switch (await (await engine).compared(set, '$file.mp4').toDart) {
        final found? => named(found.toDart, '$file.mp4'),
        null => null,
      };

  @override
  String output(String set, String file) => '$set/$file.mp4';

  @override
  Future<String?> growing(String set, String file) async => (await engine).growing(set, '$file.mp4')?.toDart; // with a name after it, browsers do not find a MediaSource

  /// As the player takes files: the name goes with the address.
  static String named(String address, String file) => '$address#${Uri.encodeComponent(file)}';
}
