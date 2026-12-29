import 'dart:async';

import 'package:flutter/material.dart';

import '../../ports/app_window.dart';

/// Keeps the player's picture in the [window] where this widget is. Where it covers what Flutter draws, what shall be seen goes
/// through `OnPicture`; where it lies below, this widget is a hole.
class VideoView extends StatefulWidget {
  final AppWindow window;
  const VideoView({super.key, required this.window});

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  Rect? _placed;

  /// While it runs the picture stays where it is. The player makes its buffers anew for every size and draws into them, which
  /// takes longer than a step of a mouse that drags the edge of the window.
  Timer? _still;

  void _place(Duration _) {
    if (!mounted) return;
    // A dialog would be behind the picture
    if (!_uncovered) {
      if (_placed != null) widget.window.placePicture(_placed = null);
      return;
    }
    final box = context.findRenderObject()! as RenderBox;
    final place = box.localToGlobal(Offset.zero) & box.size;
    if (place == _placed || _still != null) return;
    widget.window.placePicture(_placed = place);
    _still = Timer(const Duration(milliseconds: 100), () {
      _still = null;
      _place(Duration.zero);
    });
  }

  late bool _uncovered;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _uncovered = widget.window.pictureBelow || (ModalRoute.isCurrentOf(context) ?? true);
  }

  @override
  void dispose() {
    _still?.cancel();
    widget.window.placePicture(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) {
      // The place is known after the layout, which runs again whenever the size changes
      WidgetsBinding.instance.addPostFrameCallback(_place);
      return widget.window.pictureBelow
          ? const CustomPaint(painter: Hole(), child: SizedBox.expand())
          : const ColoredBox(color: Colors.black, child: SizedBox.expand());
    },
  );
}

/// Shows what lies below Flutter in the window.
class Hole extends CustomPainter {
  const Hole();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..blendMode = BlendMode.clear);

  @override
  bool shouldRepaint(Hole old) => false;
}
