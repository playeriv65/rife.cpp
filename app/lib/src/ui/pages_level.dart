import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/smoothing.dart';
import '../state/playback.dart';
import 'labels.dart';

/// Which preset, or which level by hand, the videos of other pages get: the extension keeps it.
class PagesLevel extends StatelessWidget {
  final Playback pages;
  const PagesLevel(this.pages, {super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final byHand = pages.byHand;
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message: l10n.pageVideosAbout,
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(l10n.pageVideos, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        for (final preset in Preset.values)
          _Choice(presetLabel(l10n, preset), selected: pages.preset == preset, onPressed: () => pages.preset = preset),
        MenuAnchor(
          menuChildren: [
            for (final level in pages.models.current?.levelNames ?? const <String>[])
              MenuItemButton(onPressed: () => pages.byHand = level, child: Text(levelLabel(l10n, level))),
          ],
          builder: (context, menu, _) => _Choice(
            byHand == null ? l10n.byHand : l10n.byHandLevel(levelLabel(l10n, byHand)),
            selected: byHand != null,
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            opens: true,
          ),
        ),
      ],
    );
  }
}

/// One of several, of which one is chosen.
class _Choice extends StatelessWidget {
  final String label;
  final bool selected;

  /// Whether it opens a menu.
  final bool opens;
  final VoidCallback onPressed;
  const _Choice(this.label, {required this.selected, required this.onPressed, this.opens = false});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: label,
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 20,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
              Flexible(child: ExcludeSemantics(child: Text(label))),
              if (opens) const Icon(Icons.expand_more, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
