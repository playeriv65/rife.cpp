import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/devices.dart';
import '../../state/demo_comparison.dart';
import '../../state/playback.dart';
import '../../state/recent.dart';
import '../labels.dart';
import '../preparation.dart';
import '../report.dart';
import '../room.dart';
import 'link_field.dart';
import 'path_text.dart';

/// The page before a video is open.
class Welcome extends StatefulWidget {
  final Playback playback;

  /// See [PlayPage.comparison].
  final DemoComparison? comparison;

  /// Whether a file is being dragged over the window.
  final bool highlighted;

  /// See [PanelApp.browser].
  final bool browser;
  final Devices devices;

  /// See [PanelApp.onDownloads].
  final VoidCallback? onDownloads;
  final VoidCallback onPick;
  const Welcome({
    super.key,
    required this.playback,
    required this.comparison,
    required this.highlighted,
    required this.browser,
    required this.devices,
    required this.onDownloads,
    required this.onPick,
  });

  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  bool _linking = false;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final padding = WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 24, vertical: widget.playback.handheld == null ? 18 : 14),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      color: widget.highlighted ? colorScheme.primaryContainer : colorScheme.surface,
      padding: const EdgeInsets.all(24),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const CustomPaint(size: Size.square(88), painter: _Mark()),
                      const SizedBox(height: 28),
                      if (widget.playback.handheld == null) ...[
                        Text(l10n.dropVideo, style: textTheme.headlineSmall),
                        if (widget.browser) ...[
                          const SizedBox(height: 8),
                          Text(l10n.staysHere, style: TextStyle(color: colorScheme.onSurfaceVariant)),
                        ],
                        const SizedBox(height: 28),
                      ],
                      if (_linking)
                        SizedBox(
                          width: 480,
                          child: LinkField(
                            onOpen: widget.playback.open,
                            onClose: () => setState(() => _linking = false),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              style: ButtonStyle(padding: padding),
                              onPressed: widget.onPick,
                              icon: const Icon(Icons.folder_open),
                              label: Text(l10n.openFile),
                            ),
                            OutlinedButton.icon(
                              style: ButtonStyle(padding: padding),
                              onPressed: () => setState(() => _linking = true),
                              icon: const Icon(Icons.link),
                              label: Text(l10n.openLink),
                            ),
                            if (widget.playback.demo != null)
                              OutlinedButton.icon(
                                style: ButtonStyle(padding: padding),
                                onPressed: switch (widget.comparison) {
                                  final comparison? when !_hasNoWebGpu => comparison.open,
                                  _ => widget.playback.openDemo,
                                },
                                icon: const Icon(Icons.play_circle_outline),
                                label: Text(l10n.playDemo),
                              ),
                          ],
                        ),
                      if (widget.playback.recent.all case final all when all.isNotEmpty) ...[
                        const SizedBox(height: 40),
                        SizedBox(
                          width: 560,
                          child: _Recent(playback: widget.playback, seen: all.take(5).toList()),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            // Large letters in a small window need more than there is
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
              child: SingleChildScrollView(
                child: ListenableBuilder(
                  listenable: widget.devices,
                  builder: (context, _) => _hasNoWebGpu
                      ? _noWebGpu(l10n)
                      : PreparationLine(devices: widget.devices, fps: widget.playback.fps),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Nothing to find out by a film: a browser without WebGPU never makes new frames, the program does.
  bool get _hasNoWebGpu => widget.onDownloads != null && widget.devices.failure?.code == 'no_webgpu';
  Widget _noWebGpu(L10n l10n) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    children: [
      Text(l10n.errorNoWebGpu, textAlign: TextAlign.center),
      TextButton(onPressed: widget.onDownloads, child: Text(l10n.download)),
      const ReportButton('no_webgpu'),
    ],
  );
}

/// The videos that were played last, each with how far.
class _Recent extends StatelessWidget {
  final Playback playback;
  final List<Seen> seen;
  const _Recent({required this.playback, required this.seen});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 6),
            child: Text(l10n.recentlyOpened, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
          ),
          for (final (:address, :title, :position, :duration) in seen)
            InkWell(
              onTap: () => playback.open(address),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 5, 2, 5),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          PathText(
                            placeText(address, title),
                            style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (position > Duration.zero) ...[
                      // Without it the name has more room
                      if (constraints.maxWidth >= 320 + 80 * lettersOf(context))
                        SizedBox(
                          width: 72,
                          child: LinearProgressIndicator(
                            value: position.inSeconds / duration.inSeconds,
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      SizedBox(
                        width: 56 * lettersOf(context),
                        child: Text(
                          timeText(position),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                    IconButton(
                      onPressed: () => playback.forget(address),
                      tooltip: l10n.remove,
                      icon: const Icon(Icons.close, size: 16),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The three frames of the icon (icon/icon.svg).
class _Mark extends CustomPainter {
  const _Mark();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final film = Paint()..color = const Color(0xFF77858F);
    void shape(List<Offset> points) => canvas.drawPath(Path()..addPolygon(points, true), film);
    shape(const [Offset(0, 0), Offset(14, 0), Offset(14, 4.6), Offset(4.6, 4.6), Offset(4.6, 14), Offset(0, 14)]);
    shape(const [
      Offset(24, 24),
      Offset(10, 24),
      Offset(10, 19.4),
      Offset(19.4, 19.4),
      Offset(19.4, 10),
      Offset(24, 10),
    ]);
    canvas.drawRect(const Rect.fromLTRB(5, 5, 19, 19), Paint()..color = const Color(0xFF2B74F0));
  }

  @override
  bool shouldRepaint(_Mark old) => false;
}
