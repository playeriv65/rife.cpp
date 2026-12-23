import 'package:flutter/material.dart';

import '../../state/touch.dart';

/// The film as fingers see it: `Touch` says what they do.
class Fingers extends StatelessWidget {
  final Touch touch;
  final Widget child;
  const Fingers({super.key, required this.touch, required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final Size(:width, :height) = constraints.biggest;
      var tapped = 0.0, way = 0.0;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (event) => touch.tap(event.localPosition.dx / width),
        onDoubleTapDown: (event) => tapped = event.localPosition.dx / width,
        onDoubleTap: () => touch.doubleTap(tapped),
        onVerticalDragStart: (event) => touch.startSwipe(event.localPosition.dx / width),
        onVerticalDragUpdate: (event) => touch.swipe(-event.delta.dy / height),
        onVerticalDragEnd: (_) => touch.endSwipe(),
        onVerticalDragCancel: touch.endSwipe,
        onHorizontalDragStart: (_) {
          way = 0;
          touch.startSlide();
        },
        onHorizontalDragUpdate: (event) => touch.slide((way += event.delta.dx) / width),
        onHorizontalDragEnd: (_) => touch.endSlide(),
        onLongPressStart: (_) => touch.hold(),
        onLongPressEnd: (_) => touch.release(),
        onLongPressCancel: touch.release,
        child: child,
      );
    },
  );
}
