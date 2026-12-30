import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/ui/player/on_picture.dart';

import '../support/memory_player.dart';

void main() {
  late MemoryPlayer player;
  late PictureLayers layers;
  setUp(() {
    player = MemoryPlayer();
    layers = PictureLayers(player);
  });

  /// [at]: in the picture, which begins 80 pixels from the left edge of the window. Returns when the player has what [arrived] looks for: a busy
  /// machine takes its time to read the pixels.
  Future<void> show(WidgetTester tester, Offset at, Widget? child, {bool Function(Drawing?)? arrived}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PictureScope(
          layers: layers,
          child: Padding(
            padding: const EdgeInsets.only(left: 80),
            child: Stack(
              key: layers.picture,
              children: [
                if (child != null)
                  Positioned(
                    left: at.dx,
                    top: at.dy,
                    child: OnPicture(layer: Layer.panel, child: child),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final there = arrived ?? (drawing) => (drawing != null) == (child != null);
    final waited = Stopwatch()..start();
    do {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    } while (!there(player.laid[Layer.panel.index]) && waited.elapsed < const Duration(seconds: 20));
  }

  testWidgets('the pixels of a widget go to its place on the picture, blue first', (tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await show(tester, const Offset(10, 20), Container(width: 30, height: 15, color: const Color(0xFF102030)));
    final drawing = player.laid[Layer.panel.index]!;
    expect((drawing.at, drawing.width, drawing.height), (const Offset(20, 40), 60, 30));
    expect(drawing.pixels, hasLength(60 * 30 * 4));
    expect(drawing.pixels.sublist(0, 4), [0x30, 0x20, 0x10, 0xFF]);
  });

  testWidgets('colours are multiplied with alpha', (tester) async {
    await show(tester, Offset.zero, Container(width: 8, height: 8, color: const Color(0x80FF0000)));
    final [blue, green, red, alpha] = player.laid[Layer.panel.index]!.pixels.sublist(0, 4);
    expect((blue, green, alpha), (0, 0, 0x80));
    expect(red, closeTo(0x80, 1));
  });

  testWidgets('a change is sent, nothing else is, and at the end it is taken away', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final colour = ValueNotifier(const Color(0xFFFF0000));
    final child = RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: colour,
        builder: (context, colour, _) => Container(width: 8, height: 8, color: colour),
      ),
    );
    await show(tester, Offset.zero, child);
    final first = player.laid[Layer.panel.index]!;
    await show(tester, Offset.zero, child);
    expect(identical(player.laid[Layer.panel.index]!.pixels, first.pixels), isTrue);
    colour.value = const Color(0xFF0000FF);
    await show(tester, Offset.zero, child, arrived: (drawing) => !identical(drawing!.pixels, first.pixels));
    expect(player.laid[Layer.panel.index]!.pixels.sublist(0, 4), [0xFF, 0, 0, 0xFF]);
    await show(tester, const Offset(5, 0), child, arrived: (drawing) => drawing!.at != Offset.zero);
    expect(player.laid[Layer.panel.index]!.at, const Offset(5, 0));
    await show(tester, Offset.zero, null);
    expect(player.laid, isEmpty);
  });
}
