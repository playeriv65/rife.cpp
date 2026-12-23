import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../ports/player.dart';
import '../../ports/video_area.dart';

/// Keeps the [area] where this widget is, and gives the mouse and the keys over it to the [player]. Nothing that Flutter
/// draws here can be seen while the area is shown.
class VideoView extends StatefulWidget {
  final Player player;
  final VideoArea area;
  const VideoView({super.key, required this.player, required this.area});

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  Rect? _placed;

  void _pointer(PointerEvent event) => widget.player.pointer(event, View.of(context).devicePixelRatio);

  void _place(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject()! as RenderBox;
    final place = box.localToGlobal(Offset.zero) & box.size;
    if (place == _placed) return;
    widget.area.place(_placed = place);
  }

  @override
  void dispose() {
    widget.area.place(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: (_, event) {
      widget.player.key(event);
      return KeyEventResult.handled;
    },
    child: MouseRegion(
      onExit: _pointer,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerHover: _pointer,
        onPointerDown: _pointer,
        onPointerMove: _pointer,
        onPointerUp: _pointer,
        onPointerSignal: (event) => event is PointerScrollEvent ? _pointer(event) : null,
        child: LayoutBuilder(
          builder: (context, _) {
            // The place is known after the layout, which runs again whenever the size changes
            WidgetsBinding.instance.addPostFrameCallback(_place);
            return const ColoredBox(color: Colors.black, child: SizedBox.expand());
          },
        ),
      ),
    ),
  );
}
