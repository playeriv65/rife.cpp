import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// The texts at the width they have in the app; the test font is much wider.
Future<void> loadRoboto() async {
  final fonts = p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', 'cache', 'artifacts', 'material_fonts');
  final font = File(p.join(fonts, 'Roboto-Regular.ttf')).readAsBytesSync();
  // Under the name of the font on Windows, too
  for (final name in const ['Roboto', 'Segoe UI']) {
    await (FontLoader(name)..addFont(Future.value(ByteData.sublistView(font)))).load();
  }
}
