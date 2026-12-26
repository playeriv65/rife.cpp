import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../state/devices.dart';
import '../state/playback.dart';
import '../state/tuning.dart';
import 'preparation.dart';

enum Tool {
  interpolate('video.interpolate', Icons.animation),
  slowMotion('video.slow_motion', Icons.slow_motion_video),
  compare(null, Icons.compare);

  /// The action whose options the tool shows.
  final String? action;
  final IconData icon;
  const Tool(this.action, this.icon);

  String label(L10n l10n) => switch (this) {
    interpolate => l10n.interpolate,
    slowMotion => l10n.slowMotion,
    compare => l10n.compare,
  };

  /// What goes in and what comes out.
  String about(L10n l10n) => switch (this) {
    interpolate => l10n.interpolateAbout,
    slowMotion => l10n.slowMotionAbout,
    compare => l10n.compareAbout,
  };
}

/// The list of tools. A file can be dropped on one of them.
class ToolsPage extends StatelessWidget {
  final Devices devices;

  /// null in a browser.
  final Tuning? tuning;
  final VoidCallback onSettings;

  /// The tool that would get the file that is being dragged.
  final Tool? target;
  final ValueChanged<Tool> onOpen;

  /// See [Preparation].
  final int fps;
  final bool testsItself;

  /// See [Preparation]. Its choice comes before the tools.
  final Playback? pages;
  const ToolsPage({
    super.key,
    required this.devices,
    required this.tuning,
    required this.onSettings,
    required this.target,
    required this.onOpen,
    required this.fps,
    required this.testsItself,
    required this.pages,
  });

  /// The tool whose card is at [place] in the window.
  static Tool? toolAt(Offset place) {
    for (final tool in Tool.values) {
      final card = GlobalObjectKey(tool).currentContext?.findRenderObject() as RenderBox?;
      if (card != null && card.size.contains(card.globalToLocal(place))) return tool;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final others = [for (final tool in Tool.values.skip(1)) _card(tool)];
      final preparation = Preparation(
        devices: devices,
        tuning: tuning,
        fps: fps,
        testsItself: testsItself,
        pages: pages,
        onSettings: onSettings,
      );
      final cards = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pages != null) ...[preparation, const SizedBox(height: 24)],
          _card(Tool.values.first, large: true),
          const SizedBox(height: 16),
          if (constraints.maxWidth >= 640)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [for (final card in others) Expanded(child: card)],
              ),
            )
          else
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: others),
        ],
      );
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(24),
            sliver: SliverToBoxAdapter(child: cards),
          ),
          if (pages == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                alignment: Alignment.bottomRight,
                child: preparation,
              ),
            ),
        ],
      );
    },
  );

  Widget _card(Tool tool, {bool large = false}) => _Card(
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
  const _Card({super.key, required this.tool, required this.large, required this.highlighted, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: highlighted ? colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: EdgeInsets.all(large ? 32 : 20),
          child: Row(
            spacing: large ? 28 : 20,
            children: [
              Icon(tool.icon, size: large ? 56 : 32, color: colorScheme.primary),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(tool.label(l10n), style: large ? textTheme.headlineSmall : textTheme.titleMedium),
                    Text(
                      tool.about(l10n),
                      style: (large ? textTheme.bodyLarge : textTheme.bodyMedium)?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
