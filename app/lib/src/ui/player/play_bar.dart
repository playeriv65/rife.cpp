import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/playback.dart';
import '../../model/player_status.dart';
import '../../model/smoothing.dart';
import '../labels.dart';
import 'link_field.dart';

/// Below the picture: the switch for new frames with what it does now, and ways to open a video.
class PlayBar extends StatefulWidget {
  final Playback playback;
  final bool details;
  final VoidCallback onSwitch;
  final VoidCallback onCompare;
  final VoidCallback onDetails;
  final VoidCallback onPick;
  const PlayBar({
    super.key,
    required this.playback,
    required this.details,
    required this.onSwitch,
    required this.onCompare,
    required this.onDetails,
    required this.onPick,
  });

  @override
  State<PlayBar> createState() => _PlayBarState();
}

class _PlayBarState extends State<PlayBar> {
  bool _linking = false;

  Playback get _playback => widget.playback;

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
                              child: Text(
                                _playback.motion == Motion.smooth && (_playback.right?.prepared ?? false)
                                    ? l10n.computedBefore
                                    : motionText(l10n, _playback),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_playback.right case final right? when _playback.halves.length > 1)
                      SegmentedButton(
                        showSelectedIcon: false,
                        style: const ButtonStyle(visualDensity: VisualDensity.compact),
                        segments: [
                          for (final half in _playback.halves)
                            ButtonSegment(
                              value: half,
                              label: Text(half == RightHalf.film ? l10n.filmAsItIs : half.name.toUpperCase()),
                            ),
                        ],
                        selected: {right},
                        onSelectionChanged: (chosen) => _playback.right = chosen.single,
                      ),
                    _button(
                      wide,
                      Icons.vertical_split,
                      l10n.halves,
                      widget.onCompare,
                      selected: _playback.right != null,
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
