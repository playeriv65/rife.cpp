import 'dart:math' as math;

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
