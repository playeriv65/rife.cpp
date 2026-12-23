import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/playback.dart';
import '../drop_area.dart';
import 'video_view.dart';

/// Plays a video: the picture, or a place to drop one.
class PlayPage extends StatelessWidget {
  final Playback playback;

  /// Whether a file is being dragged over the window.
  final bool highlighted;
  final VoidCallback onPick;
  const PlayPage({super.key, required this.playback, required this.highlighted, required this.onPick});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: playback,
    builder: (context, _) {
      final l10n = L10n.of(context);
      if (playback.error case final error?) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$error'),
              if (error.code == 'ended') TextButton(onPressed: playback.resume, child: const Text('resume')),
            ],
          ),
        );
      }
      if (playback.status.address == null) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: DropArea(label: l10n.dropVideo, button: l10n.chooseFile, highlighted: highlighted, onPick: onPick),
        );
      }
      return VideoView(player: playback.player, area: playback.area);
    },
  );
}
