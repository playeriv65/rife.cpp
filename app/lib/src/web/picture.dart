import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:web/web.dart';

/// The film under Flutter's canvas: the video, over it the canvas with its new frames, then the names of the halves and the subtitles, which are text of the page and
/// so have the fonts of the system.
class Picture {
  final video = HTMLVideoElement()
    ..playsInline = true
    ..preload = 'auto';

  /// A canvas belongs to one GPU device for good, so every network gets a new one.
  HTMLCanvasElement canvas = HTMLCanvasElement();
  final _box = _div('position:fixed;overflow:hidden;background:#000;display:none');
  final _frame = _div('position:absolute');
  final _halves = _div('position:absolute;inset:0;display:none');
  final _texts = _div(
    'position:absolute;inset:0;color:#fff;font-family:system-ui,sans-serif;font-weight:500;line-height:1.3;text-align:center;white-space:pre-line;'
    'text-shadow:0 0 .12em #000,0 0 .12em #000,0 0 .2em #000,0 .04em .1em #000',
  );
  static const _whole = 'position:absolute;inset:0;width:100%;height:100%;object-fit:fill';

  Picture() {
    video.style.cssText = _whole;
    _frame
      ..append(video)
      ..append(canvas)
      ..append(_halves);
    _box
      ..append(_frame)
      ..append(_texts);
    document.body!.prepend(_box);
    newCanvas();
  }

  static HTMLDivElement _div(String style) => HTMLDivElement()..style.cssText = style;

  HTMLCanvasElement newCanvas() {
    final next = HTMLCanvasElement()..style.cssText = '$_whole;visibility:hidden';
    canvas.replaceWith(next);
    return canvas = next;
  }

  Rect? _place;
  void place(Rect? place) {
    _place = place;
    _box.style.display = place == null ? 'none' : 'block';
    if (place == null) return;
    _put(_box, place);
    _fit();
  }

  static void _put(HTMLElement element, Rect place) => element.style
    ..left = '${place.left}px'
    ..top = '${place.top}px'
    ..width = '${place.width}px'
    ..height = '${place.height}px';

  double? _aspect;
  bool _fills = false;

  /// [aspect]: width over height, null: that of the video. [fills]: what is outside of the place is cut off, and there are no bars.
  void fit({required double? aspect, required bool fills}) {
    _aspect = aspect;
    _fills = fills;
    _fit();
  }

  void _fit() {
    final place = _place;
    final ratio = _aspect ?? (video.videoWidth == 0 ? 16 / 9 : video.videoWidth / video.videoHeight);
    if (place == null || place.isEmpty) return;
    final [high, wide] = [place.width / ratio, place.height];
    final height = _fills ? math.max(high, wide) : math.min(high, wide);
    final frame = Rect.fromCenter(center: place.size.center(Offset.zero), width: height * ratio, height: height);
    _put(_frame, frame);
    // The names of the halves are on the film and below the bar with its title
    _frame.style.setProperty('--names', '${math.max(14, 68 - frame.top)}px');
    _write();
  }

  /// The line between the halves and their names; null: there are none.
  void halves((String, String)? names) {
    _halves.style.display = names == null ? 'none' : 'block';
    if (names == null) return;
    _halves.textContent = '';
    _halves.append(_div('position:absolute;left:50%;top:0;bottom:0;width:2px;margin-left:-1px;background:#ffffffcf'));
    for (final (name, side) in [(names.$1, 'right'), (names.$2, 'left')]) {
      _halves.append(
        _div(
          'position:absolute;$side:calc(50% + 14px);top:var(--names);color:#fff;font:600 16px system-ui,sans-serif;text-shadow:0 0 4px #000,0 0 4px #000',
        )..textContent = name,
      );
    }
  }

  /// A line at the upper edge of the film, for some seconds.
  void say(String text) {
    final line = _div(
      'position:absolute;left:50%;top:var(--names);transform:translateX(-50%);width:max-content;max-width:88%;padding:8px 14px;border-radius:10px;'
      'background:#000c;color:#fff;font:14px/1.4 system-ui,sans-serif;text-align:center',
    )..textContent = text;
    _frame.append(line);
    Timer(const Duration(seconds: 6), () => line.remove());
  }

  List<String> _above = const [], _below = const [];
  double _size = 1, _height = 100;

  /// Subtitles at the upper edge and at [height], 100 is the lower one; [size]: 1 is the usual one.
  void texts({required List<String> above, required List<String> below, required double size, required double height}) {
    _above = above;
    _below = below;
    _size = size;
    _height = height;
    _write();
  }

  void _write() {
    final place = _place;
    if (place == null) return;
    _texts.textContent = '';
    if (_above.isEmpty && _below.isEmpty) return;
    // A narrow window has small letters, but not with the width alone
    final letters = _size * math.max(14, math.min(place.height * 0.055, place.width * 0.045));
    _texts.style.fontSize = '${letters}px';
    for (final (lines, edge) in [(_above, 'top:4%'), (_below, 'bottom:${math.min(92, 100 - _height + 3)}%')]) {
      if (lines.isNotEmpty) {
        _texts.append(_div('position:absolute;left:5%;right:5%;$edge')..textContent = lines.join('\n'));
      }
    }
  }
}
