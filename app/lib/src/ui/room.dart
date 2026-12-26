import 'dart:math' as math;

import 'package:flutter/material.dart';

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
