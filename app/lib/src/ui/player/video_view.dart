import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ports/player.dart';
import '../../ports/app_window.dart';

/// Keeps the player's picture in the [window] where this widget is, and gives the mouse and the keys over it to the [player].
/// Nothing that Flutter draws here can be seen while the picture is shown.
class VideoView extends StatefulWidget {
  final Player player;
  final AppWindow window;

  /// Keys that the player does not get.
  final Map<ShortcutActivator, VoidCallback> shortcuts;
  const VideoView({super.key, required this.player, required this.window, this.shortcuts = const {}});

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  final _focus = FocusNode();
  Rect? _placed;

  /// While it runs the picture stays where it is. The player makes its buffers anew for every size and draws into them, which
  /// takes longer than a step of a mouse that drags the edge of the window.
  Timer? _still;

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent) _focus.requestFocus();
    widget.player.pointer(event, View.of(context).devicePixelRatio);
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    for (final MapEntry(key: keys, value: act) in widget.shortcuts.entries) {
      if (keys.accepts(event, HardwareKeyboard.instance)) {
        act();
        return KeyEventResult.handled;
      }
    }
    widget.player.key(event);
    return KeyEventResult.handled;
  }

  void _place(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject()! as RenderBox;
    final place = box.localToGlobal(Offset.zero) & box.size;
    if (place == _placed || _still != null) return;
    widget.window.placePicture(_placed = place);
    _still = Timer(const Duration(milliseconds: 100), () {
      _still = null;
      _place(Duration.zero);
    });
  }

  @override
  void dispose() {
    _still?.cancel();
    widget.window.placePicture(null);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    focusNode: _focus,
    onKeyEvent: _key,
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
