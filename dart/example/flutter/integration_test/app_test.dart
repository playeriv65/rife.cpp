// The app on a device: it shows its pictures, and the engine that it brings computes what PyTorch computes. BGRA.raw is made by swift/Tests/expected.py and is an
// asset only while this test runs (.github/workflows/dart.yml)
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rife_cpp/rife_cpp.dart';
import 'package:rife_cpp_flutter_example/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the app shows its pictures', (tester) async {
    // iOS may switch accessibility on in the middle of a test, which counts that as something left behind
    tester.platformDispatcher.semanticsEnabledTestValue = false;
    addTearDown(tester.platformDispatcher.clearSemanticsEnabledTestValue);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Between())));
    for (var i = 0; i < 600 && find.byKey(const Key('pictures')).evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();
    }
    expect(find.byKey(const Key('pictures')), findsOneWidget);
  });

  test('the picture is that of PyTorch', () async {
    final all = (await rootBundle.load('BGRA.raw')).buffer.asUint8List();
    final size = all.length ~/ 3;
    Picture picture(int n) =>
        Picture(Uint8List.sublistView(all, n * size, (n + 1) * size), 482, 270, order: RifeOrder.bgra);
    final between = Interpolator(await modelFile(), level: 'full-5', cache: Directory.systemTemp.path);
    final made = await between.interpolate(picture(0), picture(1), 0.5);
    await between.close();
    var sum = 0;
    for (var i = 0; i < size; i++) {
      final difference = made.bytes[i] - all[2 * size + i];
      sum += difference * difference;
    }
    final db = 10 * log(255 * 255 / max(sum / size, 1e-9)) / ln10;
    final names = (await devices()).map((d) => d.name).join(', ');
    debugPrint('rife_cpp: ${db.toStringAsFixed(1)} dB from PyTorch, devices $names');
    expect(db, greaterThan(55));
  });
}
