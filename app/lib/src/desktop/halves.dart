import 'dart:math' as math;

/// A filter graph of FFmpeg that lays the video [file] over the right half of a picture of [width] x [height], which is no larger
/// than the screen and so can be smaller than the film.
/// `nearest`: the times of both come from different clocks and differ by less than a millisecond.
String halfFrom(String file, int width, int height) {
  final left = width ~/ 4 * 2; // as for the filter that shows the film there
  String escaped(String text, String special) => text.replaceAllMapped(RegExp('[$special]'), (m) => '\\${m[0]}');
  final name = escaped(
    escaped(file.replaceAll('\\', '/'), r"\\':"),
    r"\\'\[\],;",
  ); // for the filter, then for the graph
  return '[in]null[film];movie=$name,scale=${width - left}:$height[half];[film][half]overlay=x=$left:format=yuv420p10:ts_sync_mode=nearest[out]';
}

/// The line between the halves of a picture that compares, and what they show, as a drawing for mpv's command `osd-overlay`
/// (the format of ASS subtitles). It lies over the picture of the video, so it is as bright as subtitles are, also in HDR.
/// [space] is mpv's property `osd-dimensions`; null without a picture.
({String drawing, int width, int height})? halvesDrawing(Map<String, Object?> space, String left, String right) {
  int number(String name) => (space[name] as num? ?? 0).toInt();
  final [w, h, ml, mr, mt, mb] = [
    for (final name in const ['w', 'h', 'ml', 'mr', 'mt', 'mb']) number(name),
  ];
  final top = math.max(mt, 0), bottom = math.min(h - mb, h);
  if (w <= 0 || bottom <= top) return null;
  final middle = (ml + w - mr) ~/ 2;
  final line = math.max(2, h ~/ 540);
  final x = middle - line ~/ 2;
  final text = math.max(18, h ~/ 28), gap = text * 2 ~/ 3;
  String label(int corner, int at, String name) =>
      '{\\an$corner\\pos($at,${top + gap})\\fs$text\\b1\\bord${math.max(1, text ~/ 14)}\\shad0\\1c&HFFFFFF&\\3c&H000000&\\3a&H50&}$name';
  return (
    drawing: [
      '{\\an7\\pos(0,0)\\bord0\\shad0\\1c&HFFFFFF&\\1a&H30&\\p1}m $x $top l ${x + line} $top ${x + line} $bottom $x $bottom',
      label(9, middle - gap, left),
      label(7, middle + gap, right),
    ].join('\n'),
    width: w,
    height: h,
  );
}
