import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/player_status.dart';
import '../../ports/files.dart';
import '../../ports/player.dart';
import '../../state/devices.dart';
import '../../state/demo_comparison.dart';
import '../../state/playback.dart';
import '../labels.dart';
import '../report.dart';
import 'comparing.dart';
import 'controls_view.dart';
import 'welcome.dart';

/// Plays a video: the first page, the picture with its controls, or why there is none.
class PlayPage extends StatelessWidget {
  final Playback playback;

  /// null: there is no demo.
  final DemoComparison? comparison;
  final Files files;

  /// Whether a file is being dragged over the window.
  final bool highlighted;

  /// See [PanelApp.browser].
  final bool browser;
  final Devices devices;

  /// See [PanelApp.onDownloads].
  final VoidCallback? onDownloads;
  final VoidCallback onPick;
  const PlayPage({
    super.key,
    required this.playback,
    required this.comparison,
    required this.files,
    required this.highlighted,
    required this.browser,
    required this.devices,
    required this.onDownloads,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([playback, comparison]),
    builder: (context, _) => switch (playback) {
      _ when comparison?.waits ?? false => ComparingPage(comparison: comparison!),
      Playback(:final error?) => _Trouble(playback: playback, error: error, onPick: onPick),
      Playback(status: PlayerStatus(address: null)) => Welcome(
        playback: playback,
        comparison: comparison,
        highlighted: highlighted,
        browser: browser,
        devices: devices,
        onDownloads: onDownloads,
        onPick: onPick,
      ),
      _ => PopScope(
        canPop: false,
        onPopInvokedWithResult: (_, _) => playback.controls.back(),
        child: ControlsView(playback: playback, comparison: comparison, files: files),
      ),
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
              Text(
                playerErrorText(l10n, error, playback),
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              if (error.code == 'ended' && playback.status.address != null)
                FilledButton(
                  autofocus: true,
                  onPressed: playback.resume,
                  child: Text(l10n.resume(timeText(playback.status.position))),
                ),
              if (error.code case 'unplayable' || 'untrusted' || 'unknown_format' || 'not_a_video')
                FilledButton.tonal(onPressed: onPick, child: Text(l10n.openFile)),
              if (error.code == 'ended')
                SelectableText(error.message, style: Theme.of(context).textTheme.bodySmall, maxLines: 8),
              ReportButton(error.code),
            ],
          ),
        ),
      ),
    );
  }
}
