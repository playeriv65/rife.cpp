import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/playback.dart';
import '../labels.dart';
import 'link_field.dart';

/// Below the picture: the switch for new frames with what it does now, and ways to open a video.
class PlayBar extends StatefulWidget {
  final Playback playback;
  final bool details;
  final VoidCallback onSwitch;
  final VoidCallback onDetails;
  final VoidCallback onPick;
  const PlayBar({
    super.key,
    required this.playback,
    required this.details,
    required this.onSwitch,
    required this.onDetails,
    required this.onPick,
  });

  @override
  State<PlayBar> createState() => _PlayBarState();
}

class _PlayBarState extends State<PlayBar> {
  bool _linking = false;

  Playback get _playback => widget.playback;

  /// What the player does with the frame rate now.
  Widget _summary(L10n l10n) {
    final status = _playback.status;
    if (_playback.speedTest.wrong case final wrong?) {
      return Text(errorText(l10n, wrong), overflow: TextOverflow.ellipsis);
    }
    if (_playback.error != null) return const SizedBox.shrink();
    final text = switch (status.smoothing) {
      final smoothing? => '${rateText(l10n, status)}  ·  ${qualityLabel(l10n, smoothing.quality)}',
      null when _playback.notSmooth != null => l10n.notSmooth,
      null when _playback.smooth && status.playing => l10n.preparing,
      null => l10n.fps(shortNumber(status.sourceFps)),
    };
    return Text(text, overflow: TextOverflow.ellipsis);
  }

  /// With its name where there is room: a tooltip would be behind the picture.
  Widget _button(bool wide, IconData icon, String name, VoidCallback onPressed, {bool selected = false}) => wide
      ? TextButton.icon(
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(name),
          style: selected
              ? TextButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.secondaryContainer)
              : null,
        )
      : IconButton(
          isSelected: selected,
          onPressed: onPressed,
          icon: Icon(icon, semanticLabel: name),
        );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _linking
              ? LinkField(onOpen: _playback.open, onClose: () => setState(() => _linking = false))
              : Row(
                  spacing: 8,
                  children: [
                    Switch(value: _playback.smooth, onChanged: (_) => widget.onSwitch()),
                    Expanded(
                      child: Row(
                        spacing: 16,
                        children: [
                          Text(l10n.smooth, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Expanded(
                            child: DefaultTextStyle.merge(
                              style: TextStyle(color: colors.onSurfaceVariant),
                              child: _summary(l10n),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _button(wide, Icons.folder_open, l10n.openFile, widget.onPick),
                    _button(wide, Icons.link, l10n.openLink, () => setState(() => _linking = true)),
                    _button(wide, Icons.insights, l10n.details, widget.onDetails, selected: widget.details),
                  ],
                ),
        ),
      ),
    );
  }
}
