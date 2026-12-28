import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/act.dart';
import '../../model/media.dart';
import '../../state/controls.dart';
import '../labels.dart';
import 'on_picture.dart';
import 'parts.dart';

/// The video from its beginning to its end: what was played, what is read already, the chapters. Under the mouse it shows what is there.
class SeekBar extends StatefulWidget {
  final Controls controls;
  const SeekBar({super.key, required this.controls});

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double get _height => PictureScope.onPhone(context) ? Look.finger : 24;

  /// The part of the width where the mouse is.
  double? _at;
  Uint8List? _glance;
  Duration? _asked;

  Controls get _controls => widget.controls;
  Duration get _duration => _controls.playback.status.duration;

  void _hover(double x, double width) {
    setState(() => _at = (x / width).clamp(0, 1));
    _look();
  }

  Future<void> _look() async {
    final at = _at;
    if (at == null) return;
    // A step of the mouse is less than what tells two pictures apart
    final time = _duration * ((at * 400).round() / 400);
    if (time == _asked) return;
    _asked = time;
    final glance = await _controls.playback.player.glance(time);
    if (mounted && _at != null && glance != null) setState(() => _glance = glance);
  }

  void _leave() => setState(() => _at = _glance = _asked = null);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onExit: (_) => _controls.dragged == null ? _leave() : null,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerHover: (event) => _hover(event.localPosition.dx, width),
          onPointerDown: (event) {
            if (event.buttons != kPrimaryButton || _duration == Duration.zero) return;
            _hover(event.localPosition.dx, width);
            _controls.drag(_duration * _at!);
          },
          onPointerMove: (event) {
            if (_controls.dragged == null) return;
            _hover(event.localPosition.dx, width);
            _controls.drag(_duration * _at!);
          },
          onPointerUp: (event) {
            _controls.drop();
            if (!(Offset.zero & Size(width, _height)).contains(event.localPosition)) _leave();
          },
          onPointerCancel: (_) => _controls.drop(),
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent) return;
            GestureBinding.instance.pointerSignalResolver.register(
              event,
              (_) => _controls.act(event.scrollDelta.dy > 0 ? Act.back : Act.forward),
            );
          },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ListenableBuilder(
                listenable: _controls.playback.player.position,
                builder: (context, _) {
                  final position = _controls.dragged ?? _controls.playback.player.position.value;
                  // A pixel is the smallest step that can be seen
                  double pixels(Duration time) => _duration == Duration.zero
                      ? 0
                      : (width * time.inMicroseconds / _duration.inMicroseconds).roundToDouble();
                  return Semantics(
                    label: L10n.of(context).position,
                    value: timeText(position),
                    child: CustomPaint(
                      size: Size(width, _height),
                      painter: _Bar(
                        played: pixels(position),
                        buffered: pixels(_controls.media.buffered),
                        chapters: [for (final chapter in _controls.media.chapters) pixels(chapter.start)],
                        section: (_controls.media.sectionStart, _controls.media.sectionEnd) == (null, null)
                            ? null
                            : (
                                pixels(_controls.media.sectionStart ?? Duration.zero),
                                pixels(_controls.media.sectionEnd ?? _duration),
                              ),
                        hovered: _at != null,
                      ),
                    ),
                  );
                },
              ),
              if (_at case final at? when _duration > Duration.zero)
                Positioned(
                  bottom: _height,
                  left: 0,
                  width: width,
                  child: CustomSingleChildLayout(
                    delegate: _Above(at * width),
                    child: OnPicture(
                      layer: Layer.glance,
                      child: _Glance(picture: _glance, time: _duration * at, chapter: _chapterAt(_duration * at)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  String? _chapterAt(Duration time) => chapterAt(_controls.media.chapters, time)?.title;
}

Chapter? chapterAt(List<Chapter> chapters, Duration time) =>
    chapters.lastWhere((chapter) => chapter.start <= time, orElse: () => const Chapter('', Duration.zero));

/// Centered over a place of the bar, and never beyond its ends.
class _Above extends SingleChildLayoutDelegate {
  final double x;
  _Above(this.x);

  @override
  Size getSize(BoxConstraints constraints) => Size(constraints.maxWidth, 0);
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(maxWidth: constraints.maxWidth);
  @override
  Offset getPositionForChild(Size size, Size child) =>
      Offset((x - child.width / 2).clamp(0, math.max(0, size.width - child.width)).roundToDouble(), -child.height - 4);
  @override
  bool shouldRelayout(_Above old) => x != old.x;
}

class _Glance extends StatelessWidget {
  final Uint8List? picture;
  final Duration time;
  final String? chapter;
  const _Glance({required this.picture, required this.time, required this.chapter});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width < 700 ? 160.0 : 224.0;
    return Container(
      decoration: BoxDecoration(
        color: Look.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Look.edge),
      ),
      clipBehavior: Clip.antiAlias,
      constraints: BoxConstraints(maxWidth: width),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (picture case final picture?)
            Image.memory(
              picture,
              width: width,
              fit: BoxFit.fitWidth,
              gaplessPlayback: true,
              excludeFromSemantics: true,
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              [timeText(time), if (chapter case final name? when name.isNotEmpty) name].join('  ·  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Look.text,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                fontFeatures: Look.figures,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends CustomPainter {
  final double played;
  final double buffered;
  final List<double> chapters;
  final (double, double)? section;
  final bool hovered;
  _Bar({
    required this.played,
    required this.buffered,
    required this.chapters,
    required this.section,
    required this.hovered,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final half = hovered ? 3.0 : 2.0, middle = size.height / 2;
    // The chapters are gaps
    final starts = [0.0, ...chapters.where((x) => x > 2 && x < size.width - 2), size.width + 2];
    void line(double from, double to, Color color) {
      final paint = Paint()..color = color;
      for (var i = 0; i + 1 < starts.length; i++) {
        final left = math.max(from, starts[i]), right = math.min(to, starts[i + 1] - 2);
        if (right > left) {
          canvas.drawRRect(
            RRect.fromLTRBR(left, middle - half, right, middle + half, const Radius.circular(1.5)),
            paint,
          );
        }
      }
    }

    line(0, size.width, const Color(0x4DFFFFFF));
    line(played, math.max(played, buffered), const Color(0x66FFFFFF));
    line(0, played, Look.accent);
    if (section case (final from, final to)) {
      final paint = Paint()..color = const Color(0xFFFFC145);
      canvas
        ..drawRect(Rect.fromLTRB(from, middle + half + 2, to, middle + half + 4), paint)
        ..drawRect(Rect.fromLTRB(from - 1, middle - 6, from + 1, middle + half + 4), paint)
        ..drawRect(Rect.fromLTRB(to - 1, middle - 6, to + 1, middle + half + 4), paint);
    }
    canvas.drawCircle(Offset(played.clamp(6, size.width - 6), middle), hovered ? 7 : 6, Paint()..color = Look.text);
  }

  @override
  bool shouldRepaint(_Bar old) =>
      played != old.played ||
      buffered != old.buffered ||
      hovered != old.hovered ||
      section != old.section ||
      chapters.length != old.chapters.length ||
      chapters.indexed.any((e) => e.$2 != old.chapters[e.$1]);
}
