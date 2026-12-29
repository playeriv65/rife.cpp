import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import 'room.dart';

enum Tool {
  interpolate('video.interpolate', Icons.animation),
  slowMotion('video.slow_motion', Icons.slow_motion_video),
  compare(null, Icons.compare),

  /// New frames in the players that the user has.
  players(null, Icons.extension_outlined),

  /// The same in the browsers.
  browsers(null, Icons.public),

  /// New frames in the videos of web sites, on a phone.
  browser(null, Icons.public);

  /// The action whose options the tool shows.
  final String? action;
  final IconData icon;

  /// Whether files can be given to it.
  bool get takesFiles => this != players && this != browsers && this != browser;
  const Tool(this.action, this.icon);

  String label(L10n l10n) => switch (this) {
    interpolate => l10n.interpolate,
    slowMotion => l10n.slowMotion,
    compare => l10n.compare,
    players => l10n.setUpPlayers,
    browsers => l10n.browserExtension,
    browser => l10n.webBrowser,
  };

  /// What goes in and what comes out.
  String about(L10n l10n) => switch (this) {
    interpolate => l10n.interpolateAbout,
    slowMotion => l10n.slowMotionAbout,
    compare => l10n.compareAbout,
    players => l10n.setUpPlayersAbout,
    browsers => l10n.browserExtensionAbout,
    browser => l10n.webBrowserAbout,
  };
}

/// The list of tools. A file can be dropped on one of them.
class ToolsPage extends StatelessWidget {
  final List<Tool> tools;

  /// The tool that would get the file that is being dragged.
  final Tool? target;
  final ValueChanged<Tool> onOpen;
  const ToolsPage({super.key, required this.tools, required this.target, required this.onOpen});

  /// The tool for files whose card is at [place] in the window.
  static Tool? toolAt(Offset place) {
    for (final tool in Tool.values.where((tool) => tool.takesFiles)) {
      final card = GlobalObjectKey(tool).currentContext?.findRenderObject() as RenderBox?;
      if (card != null && card.size.contains(card.globalToLocal(place))) return tool;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final l10n = L10n.of(context);
      final others = [for (final tool in tools.skip(1)) _card(tool)];
      final names = [for (final tool in tools.skip(1)) tool.label(l10n)];
      // The sentence below a name needs more than a short name
      final needed =
          _Card.around +
          math.max(widthOf(context, names, Theme.of(context).textTheme.titleMedium), 120 * lettersOf(context));
      final margin = pageMargin(context, constraints.maxWidth);
      final first = widthOf(context, tools.first.label(l10n).split(' '), Theme.of(context).textTheme.headlineSmall);
      return SingleChildScrollView(
        padding: EdgeInsets.all(margin),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            _card(tools.first, large: true, above: constraints.maxWidth - 2 * margin < _Card.aroundLarge + first),
            if (constraints.maxWidth - 2 * margin >= others.length * (needed + 16) - 16)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [for (final card in others) Expanded(child: card)],
                ),
              )
            else
              ...others,
          ],
        ),
      );
    },
  );

  Widget _card(Tool tool, {bool large = false, bool above = false}) => _Card(
    above: above,
    key: GlobalObjectKey(tool),
    tool: tool,
    large: large,
    highlighted: tool == target,
    onOpen: () => onOpen(tool),
  );
}

class _Card extends StatelessWidget {
  final Tool tool;
  final bool large;
  final bool highlighted;
  final VoidCallback onOpen;

  /// Whether the icon stands above the texts, because a word has no room beside it.
  final bool above;

  /// Of a card that is not large, beside its texts.
  static const around = 20 + 32 + 20 + 20.0;

  /// The same of the large one.
  static const aroundLarge = 32 + 56 + 28 + 32.0;
  const _Card({
    super.key,
    required this.tool,
    required this.large,
    required this.highlighted,
    required this.above,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final name = large && !above ? textTheme.headlineSmall : textTheme.titleMedium;
    final texts = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(tool.label(l10n), style: name),
        Text(
          tool.about(l10n),
          style: (large ? textTheme.bodyLarge : textTheme.bodyMedium)?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      ],
    );
    final icon = Icon(tool.icon, size: large ? 56 : 32, color: colorScheme.primary);
    final gap = large ? 28.0 : 20.0;
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: highlighted ? colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: EdgeInsets.all(large ? 32 : 20),
          child: above
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: gap / 2, children: [icon, texts])
              : Row(
                  spacing: gap,
                  children: [
                    icon,
                    Expanded(child: texts),
                  ],
                ),
        ),
      ),
    );
  }
}
