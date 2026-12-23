import 'package:flutter/material.dart';

/// A path in one line. Where it has no room its first folders are left out: the last ones tell two files apart.
class PathText extends StatelessWidget {
  final String path;
  final TextStyle? style;
  const PathText(this.path, {super.key, this.style});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(context).style.merge(this.style);
      final painter = TextPainter(textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context));
      bool fits(String text) {
        painter
          ..text = TextSpan(text: text, style: style)
          ..layout();
        return painter.width <= constraints.maxWidth;
      }

      var shown = path;
      for (final folder in RegExp(r'[/\\]').allMatches(path)) {
        if (fits(shown)) break;
        shown = '…${path.substring(folder.start)}';
      }
      painter.dispose();
      return Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    },
  );
}
