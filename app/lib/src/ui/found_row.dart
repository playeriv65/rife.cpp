import 'package:flutter/material.dart';

import 'room.dart';

/// A program of the user that can have new frames: what it is, how it stands with it, and what can be done.
class FoundRow extends StatelessWidget {
  final String title;
  final String? place;
  final List<Widget> lines;
  final List<Widget> buttons;

  /// What stands below all of it, over the whole width.
  final Widget? below;
  const FoundRow({super.key, required this.title, this.place, required this.lines, required this.buttons, this.below});

  /// The name with the place behind it, or below where that has no room.
  Widget _heading(TextTheme textTheme, ColorScheme colorScheme) => LayoutBuilder(
    builder: (context, constraints) {
      final name = Text(title, style: textTheme.titleMedium);
      if (place == null) return name;
      final folder = Text(
        place!,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodySmall!.copyWith(color: colorScheme.onSurfaceVariant),
      );
      final least =
          widthOf(context, [title], textTheme.titleMedium) + 12 + widthOf(context, [r'C:\folder'], folder.style);
      return constraints.maxWidth < least
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, folder])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              spacing: 12,
              children: [
                name,
                Expanded(child: folder),
              ],
            );
    },
  );

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final text = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [_heading(textTheme, colorScheme), ...lines],
            );
            final side = Wrap(spacing: 8, runSpacing: 8, children: buttons);
            final row = constraints.maxWidth < 560
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [text, side])
                : Row(
                    spacing: 16,
                    children: [
                      Expanded(child: text),
                      side,
                    ],
                  );
            return below == null
                ? row
                : Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 16, children: [row, below!]);
          },
        ),
      ),
    );
  }
}
