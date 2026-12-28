import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'roboto.dart';

/// Where the tests of the pages put pictures of them, by PICTURES; CJK_FONT is a file for Chinese texts. null: nowhere.
final _folder = Platform.environment['PICTURES'];

/// The letters of the app and, for pictures, its icons.
Future<void> loadFonts() async {
  await loadRoboto();
  if (_folder == null) return;
  for (final (name, file) in [
    (
      'MaterialIcons',
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ),
    if (Platform.environment['CJK_FONT'] case final font?) ('Noto Sans CJK SC', font),
  ]) {
    final bytes = ByteData.sublistView(File(file).readAsBytesSync());
    await (FontLoader(name)..addFont(Future.value(bytes))).load();
  }
}

/// A picture of the [RepaintBoundary] with the key [app].
Future<void> takePicture(WidgetTester tester, GlobalKey app, String name) async {
  if (_folder case final folder?) {
    await tester.runAsync(() async {
      final image = await (app.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(p.join(folder, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }
}
