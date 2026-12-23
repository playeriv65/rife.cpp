import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/smoothing.dart';
import '../../ports/player.dart';
import '../../state/playback.dart';
import '../../state/preferences.dart';
import '../labels.dart';
import 'play_bar.dart';
import 'smoothing_panel.dart';
import 'video_view.dart';
import 'welcome.dart';

/// Plays a video. The controls on the picture belong to the player; here is what they do not have: opening, and the new
/// frames.
class PlayPage extends StatefulWidget {
  final Playback playback;
  final Preferences preferences;

  /// Whether a file is being dragged over the window.
  final bool highlighted;
  final VoidCallback onPick;
  const PlayPage({
    super.key,
    required this.playback,
    required this.preferences,
    required this.highlighted,
    required this.onPick,
  });

  @override
  State<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends State<PlayPage> {
  bool _details = false;

  Playback get _playback => widget.playback;

  void _switch() {
    final l10n = L10n.of(context);
    _playback.smooth = !_playback.smooth;
    // In full screen nothing else shows it
    if (_playback.status.fullScreen) _playback.player.say(_playback.smooth ? l10n.smoothOn : l10n.smoothOff);
  }

  void _compare() => _showRight(_playback.right == null ? RightHalf.film : null);

  /// The key goes through all that there is to compare with, as full screen has no buttons for it.
  void _compareNext() {
    final halves = [null, ..._playback.halves];
    _showRight(halves[(halves.indexOf(_playback.right) + 1) % halves.length]);
  }

  void _showRight(RightHalf? right) {
    final l10n = L10n.of(context);
    _playback.right = right;
    // The names of the others are on the picture
    final text = switch (right) {
      null => l10n.halvesOff,
      RightHalf.film => l10n.halvesOn,
      _ => null,
    };
    if (_playback.status.fullScreen && text != null) _playback.player.say(text);
  }

  Widget _picture() {
    if (_playback.error case final error?) return _Trouble(playback: _playback, error: error, onPick: widget.onPick);
    return VideoView(
      player: _playback.player,
      window: _playback.window,
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.tab): _switch,
        const SingleActivator(LogicalKeyboardKey.keyC): _compareNext,
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _playback,
    builder: (context, _) {
      if (_playback.status.address == null && _playback.error == null) {
        return Welcome(
          playback: _playback,
          preferences: widget.preferences,
          highlighted: widget.highlighted,
          onPick: widget.onPick,
        );
      }
      final alone = _playback.status.fullScreen;
      return Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(child: _picture()),
                if (_details && !alone) SizedBox(width: 304, child: SmoothingPanel(playback: _playback)),
              ],
            ),
          ),
          if (!alone)
            PlayBar(
              playback: _playback,
              details: _details,
              onSwitch: _switch,
              onCompare: _compare,
              onDetails: () => setState(() => _details = !_details),
              onPick: widget.onPick,
            ),
        ],
      );
    },
  );
}

/// Says why no video plays, and what can be done.
class _Trouble extends StatelessWidget {
  final Playback playback;
  final PlayerException error;
  final VoidCallback onPick;
  const _Trouble({required this.playback, required this.error, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            spacing: 24,
            children: [
              Text(playerErrorText(l10n, error, playback.asked), style: Theme.of(context).textTheme.titleMedium),
              if (error.code == 'ended' && playback.status.address != null)
                FilledButton(
                  autofocus: true,
                  onPressed: playback.resume,
                  child: Text(l10n.resume(timeText(playback.status.position))),
                ),
              if (error.code == 'unplayable') FilledButton.tonal(onPressed: onPick, child: Text(l10n.openFile)),
              if (error.code == 'ended')
                SelectableText(error.message, style: Theme.of(context).textTheme.bodySmall, maxLines: 8),
            ],
          ),
        ),
      ),
    );
  }
}
