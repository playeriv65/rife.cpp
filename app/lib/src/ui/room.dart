import 'dart:math' as math;

import 'package:flutter/material.dart';

/// How large the user has the letters: 1 as usual, 2 twice as large.
double lettersOf(BuildContext context) => MediaQuery.textScalerOf(context).scale(12) / 12;

/// The text of a chip, which goes on in a second line where the page is narrower than it.
Text chipText(String text) => Text(text, softWrap: true, maxLines: 3);

/// How wide the widest of these [texts] is in a line, at the size of letters that the user has chosen. With it a layout takes its wide form
/// wherever that fits.
double widthOf(BuildContext context, Iterable<String> texts, [TextStyle? style]) {
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  );
  final whole = DefaultTextStyle.of(context).style.merge(style);
  var width = 0.0;
  for (final text in texts) {
    painter
      ..text = TextSpan(text: text, style: whole)
      ..layout();
    width = math.max(width, painter.width);
  }
  painter.dispose();
  return width.ceilToDouble();
}
