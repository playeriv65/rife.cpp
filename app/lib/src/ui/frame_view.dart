import 'package:flutter/material.dart';

import '../state/frame_player.dart';

/// The pictures of a [FramePlayer]: one, or two side by side or on both sides of a divider that can be dragged.
class FrameView extends StatefulWidget {
  final FramePlayer player;
  final bool sideBySide;

  /// A text for each picture.
  final List<String> captions;
  const FrameView({super.key, required this.player, this.sideBySide = false, this.captions = const []});

  @override
  State<FrameView> createState() => _FrameViewState();
}

class _FrameViewState extends State<FrameView> {
  double _divider = 0.5;

  /// Picture [i] in the largest box of its shape, with its caption in the upper corner on the side of [corner].
  Widget _picture(int i, {Alignment corner = Alignment.topLeft}) => Stack(
    fit: StackFit.expand,
    children: [
      ListenableBuilder(
        listenable: widget.player,
        builder: (context, _) => RawImage(
          image: widget.player.images.elementAtOrNull(i),
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
        ),
      ),
      if (widget.captions.elementAtOrNull(i) case final caption?) Align(alignment: corner, child: _Caption(caption)),
    ],
  );

  Widget _divided(BoxConstraints box) {
    void moveDivider(Offset position) => setState(() => _divider = (position.dx / box.maxWidth).clamp(0, 1));
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        onTapDown: (details) => moveDivider(details.localPosition),
        onHorizontalDragUpdate: (details) => moveDivider(details.localPosition),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _picture(1, corner: Alignment.topRight),
            ClipRect(clipper: _LeftOf(_divider), child: _picture(0)),
            Align(
              alignment: Alignment(_divider * 2 - 1, 0),
              child: const VerticalDivider(width: 2, thickness: 2, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final FrameView(:player, :sideBySide) = widget;

    // Fits the shape of the video into the room, and has the pictures read at that size.
    Widget fitted(Widget Function(BoxConstraints) builder) => Center(
      child: AspectRatio(
        aspectRatio: player.aspectRatio,
        child: LayoutBuilder(
          builder: (context, box) {
            player.resize(box.biggest * MediaQuery.devicePixelRatioOf(context));
            return builder(box);
          },
        ),
      ),
    );

    return switch (player.clips.length) {
      1 => fitted((_) => _picture(0)),
      _ when sideBySide => Row(
        spacing: 8,
        children: [for (var i = 0; i < 2; i++) Expanded(child: fitted((_) => _picture(i)))],
      ),
      _ => fitted(_divided),
    };
  }
}

class _LeftOf extends CustomClipper<Rect> {
  final double divider;
  const _LeftOf(this.divider);

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, 0, size.width * divider, size.height);

  @override
  bool shouldReclip(_LeftOf old) => old.divider != divider;
}

class _Caption extends StatelessWidget {
  final String text;
  const _Caption(this.text);

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.all(8),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
    child: Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Colors.white)),
  );
}
