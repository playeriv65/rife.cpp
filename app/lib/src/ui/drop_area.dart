import 'package:flutter/material.dart';

/// Shows where to drop files, with a button that chooses them.
class DropArea extends StatelessWidget {
  /// null where nothing can be dropped.
  final String? label;
  final String button;
  final bool highlighted;
  final VoidCallback onPick;
  const DropArea({
    super.key,
    required this.label,
    required this.button,
    this.highlighted = false,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: highlighted ? colorScheme.primaryContainer : colorScheme.surface,
        border: Border.all(color: colorScheme.primary, width: 1.5),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          spacing: 16,
          children: [
            if (label case final label?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(label, style: textTheme.titleMedium, textAlign: TextAlign.center),
              ),
            FilledButton(onPressed: onPick, child: Text(button)),
          ],
        ),
      ),
    );
  }
}
