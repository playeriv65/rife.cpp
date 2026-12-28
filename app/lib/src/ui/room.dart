import 'dart:math' as math;

import 'package:flutter/material.dart';

/// How large the user has the letters: 1 as usual, 2 twice as large.
double lettersOf(BuildContext context) => MediaQuery.textScalerOf(context).scale(12) / 12;

/// Whether what is pressed has the size for a finger, as on a phone.
bool _forFingers(BuildContext context) => Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded;

/// Beside what stands on a page of this [width].
double pageMargin(BuildContext context, double width) => _forFingers(context) && width < 720 ? 16 : 24;

/// Between lines of buttons that are to be [gap] apart. On a phone a button takes a finger's height and shows less of it.
double lineGap(BuildContext context, double gap) => _forFingers(context) ? math.max(0, gap - 8) : gap;

/// [buttons] without a ground, which begin with their text where the lines above them do.
Widget inLine(Widget buttons) => Transform.translate(offset: const Offset(-12, 0), child: buttons);

/// Around the sign of an [IconButton], which stands in line with other things by its sign.
double aroundIcon(BuildContext context) => ((_forFingers(context) ? kMinInteractiveDimension : 40) - 24) / 2;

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
